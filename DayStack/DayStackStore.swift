import Combine
import Foundation
import UIKit

enum DayStackRenderSizing {
    static let exportSize = CGSize(width: 1290, height: 2200)
    static let previewWidth: CGFloat = 860

    static var previewSize: CGSize {
        CGSize(width: previewWidth, height: (previewWidth * exportSize.height / exportSize.width).rounded())
    }

    static var aspectRatio: CGFloat {
        exportSize.width / exportSize.height
    }
}

@MainActor
final class DayStackStore: ObservableObject {
    @Published private(set) var stickers: [StickerRecord] = []

    private let fileManager = FileManager.default
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var pendingSaveTask: Task<Void, Never>?
    private var imageCache: [String: UIImage] = [:]

    init() {
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        load()
        reconcileStoredFiles()
        #if DEBUG
        if let stressCount = Self.debugIntegerArgument(named: "-daystackStressStickerCount") {
            seedStressStickers(count: stressCount)
        } else if !ProcessInfo.processInfo.arguments.contains("-daystackNoDemoSeed") {
            seedDemoIfNeeded()
        }
        #endif
    }

    var todayKey: String {
        Date().dayStackKey
    }

    func stickers(for dayKey: String) -> [StickerRecord] {
        stickers
            .filter { $0.dayKey == dayKey }
            .sorted { $0.createdAt < $1.createdAt }
    }

    func daySummaries() -> [DaySummary] {
        let grouped = Dictionary(grouping: stickers, by: \.dayKey)
        return grouped.compactMap { key, records in
            guard let date = DayStackFormatters.dayKey.date(from: key) else { return nil }
            return DaySummary(dayKey: key, date: date, count: records.count)
        }
        .sorted { $0.date > $1.date }
    }

    func addCandidates(_ candidates: [StickerCandidate], to dayKey: String? = nil) {
        let key = dayKey ?? todayKey
        let xOffsets: [Double] = [-0.18, -0.08, 0.04, 0.14, -0.13, 0.10]
        let baseDate = Date()
        for (index, candidate) in candidates.enumerated() {
            let id = candidate.id
            guard let fileName = saveStickerImage(candidate.image, id: id) else { continue }
            let xOffset = xOffsets[index % xOffsets.count]
            let yOffset = Double(index % 3) * 0.014
            let record = StickerRecord(
                id: id,
                dayKey: key,
                label: candidate.label,
                fileName: fileName,
                createdAt: baseDate.addingTimeInterval(Double(index) * 0.012),
                normalizedPosition: CodablePoint(x: min(max(0.22, 0.5 + xOffset), 0.78), y: 0.30 + yOffset),
                rotation: Double.random(in: -0.14...0.14),
                scale: 1.0
            )
            stickers.append(record)
        }
        save()
    }

    func updateStickerPose(id: UUID, normalizedPosition: CGPoint, rotation: CGFloat) {
        updateStickerPoses([
            StickerPoseUpdate(id: id, normalizedPosition: normalizedPosition, rotation: rotation)
        ])
    }

    func updateStickerPoses(_ updates: [StickerPoseUpdate]) {
        guard !updates.isEmpty else { return }

        var nextStickers = stickers
        var didChange = false
        for update in updates {
            guard let index = nextStickers.firstIndex(where: { $0.id == update.id }) else { continue }
            let old = nextStickers[index]
            let newX = min(max(0, Double(update.normalizedPosition.x)), 1)
            let newY = min(max(0, Double(update.normalizedPosition.y)), 1)
            let moved = abs(old.normalizedPosition.x - newX) > 0.006 || abs(old.normalizedPosition.y - newY) > 0.006
            let rotated = abs(old.rotation - Double(update.rotation)) > 0.02
            guard moved || rotated else { continue }

            nextStickers[index].normalizedPosition = CodablePoint(x: newX, y: newY)
            nextStickers[index].rotation = Double(update.rotation)
            didChange = true
        }

        guard didChange else { return }
        stickers = nextStickers
        scheduleSave()
    }

    func flushPendingSave() {
        save()
    }

    func image(for record: StickerRecord) -> UIImage? {
        cachedImage(for: record.fileName)
    }

    func delete(_ record: StickerRecord) {
        stickers.removeAll { $0.id == record.id }
        imageCache[record.fileName] = nil
        try? fileManager.removeItem(at: stickerDirectory.appendingPathComponent(record.fileName))
        save()
    }

    func deleteDay(_ dayKey: String) {
        let records = stickers(for: dayKey)
        for record in records {
            imageCache[record.fileName] = nil
            try? fileManager.removeItem(at: stickerDirectory.appendingPathComponent(record.fileName))
        }
        stickers.removeAll { $0.dayKey == dayKey }
        save()
    }

    func renderedDayImageAsync(dayKey: String, size: CGSize = DayStackRenderSizing.exportSize) async -> UIImage {
        let payload = dayRenderPayload(for: dayKey)
        return await Task.detached(priority: .userInitiated) {
            DayImageRenderer.render(payload: payload, size: size)
        }.value
    }

    func renderedDayImage(dayKey: String, size: CGSize = DayStackRenderSizing.exportSize) -> UIImage {
        DayImageRenderer.render(payload: dayRenderPayload(for: dayKey), size: size)
    }

    func shareImageURL(for dayKey: String) async -> URL? {
        let payload = dayRenderPayload(for: dayKey)
        let url = documentDirectory.appendingPathComponent("DayStack-\(dayKey).png")
        return await Task.detached(priority: .userInitiated) {
            let image = DayImageRenderer.render(payload: payload)
            guard let data = image.pngData() else { return nil }
            do {
                try data.write(to: url, options: [.atomic])
                return url
            } catch {
                return nil
            }
        }.value
    }

    private func dayRenderPayload(for dayKey: String) -> DayRenderPayload {
        DayRenderPayload(
            dayKey: dayKey,
            records: stickers(for: dayKey),
            stickerDirectory: stickerDirectory
        )
    }

    private func cachedImage(for fileName: String) -> UIImage? {
        if let cached = imageCache[fileName] {
            return cached
        }
        let url = stickerDirectory.appendingPathComponent(fileName)
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        imageCache[fileName] = image
        return image
    }

    private var documentDirectory: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var stickerDirectory: URL {
        let directory = documentDirectory.appendingPathComponent("Stickers", isDirectory: true)
        if !fileManager.fileExists(atPath: directory.path) {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return directory
    }

    private var recordsURL: URL {
        documentDirectory.appendingPathComponent("daystack-records.json")
    }

    private func saveStickerImage(_ image: UIImage, id: UUID) -> String? {
        let fileName = "\(id.uuidString).png"
        let url = stickerDirectory.appendingPathComponent(fileName)
        let storedImage = image.dayStackStickerStorageImage()
        guard let data = storedImage.pngData() else { return nil }
        do {
            try data.write(to: url, options: [.atomic])
            imageCache[fileName] = storedImage
            return fileName
        } catch {
            return nil
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: recordsURL) else { return }
        stickers = (try? decoder.decode([StickerRecord].self, from: data)) ?? []
    }

    private func reconcileStoredFiles() {
        let directory = stickerDirectory
        let storedFileNames = Set((try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? [])
        let validStickers = stickers.filter { storedFileNames.contains($0.fileName) }
        let removedMissingRecords = validStickers.count != stickers.count
        if removedMissingRecords {
            stickers = validStickers
        }

        let referencedFileNames = Set(stickers.map(\.fileName))
        for fileName in storedFileNames where fileName.hasSuffix(".png") && !referencedFileNames.contains(fileName) {
            try? fileManager.removeItem(at: directory.appendingPathComponent(fileName))
            imageCache[fileName] = nil
        }

        if removedMissingRecords {
            save()
        }
    }

    private func save() {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        guard let data = try? encoder.encode(stickers) else { return }
        try? data.write(to: recordsURL, options: [.atomic])
    }

    private func scheduleSave() {
        pendingSaveTask?.cancel()
        pendingSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 750_000_000)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private func seedDemoIfNeeded() {
        guard stickers.isEmpty else { return }
        let demo = DemoStickerFactory.makeDemoCandidates()
        addCandidates(demo)
    }

    #if DEBUG
    private static func debugIntegerArgument(named name: String) -> Int? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name) else { return nil }
        let valueIndex = arguments.index(after: index)
        guard arguments.indices.contains(valueIndex) else { return nil }
        return Int(arguments[valueIndex])
    }

    private func seedStressStickers(count: Int) {
        for record in stickers {
            imageCache[record.fileName] = nil
            try? fileManager.removeItem(at: stickerDirectory.appendingPathComponent(record.fileName))
        }
        stickers.removeAll()

        let templates = DemoStickerFactory.makeDemoCandidates()
        guard !templates.isEmpty else { return }

        let key = todayKey
        let clampedCount = min(max(count, 1), 80)
        for index in 0..<clampedCount {
            let template = templates[index % templates.count]
            let id = UUID()
            guard let fileName = saveStickerImage(template.image, id: id) else { continue }
            let column = index % 7
            let row = index / 7
            let x = 0.18 + Double(column) * 0.105
            let y = 0.34 + Double(row % 3) * 0.014
            let record = StickerRecord(
                id: id,
                dayKey: key,
                label: template.label,
                fileName: fileName,
                createdAt: Date().addingTimeInterval(Double(index) * 0.035),
                normalizedPosition: CodablePoint(x: min(max(x, 0.16), 0.84), y: min(y, 0.84)),
                rotation: Double.random(in: -0.16...0.16),
                scale: 1.0
            )
            stickers.append(record)
        }

        save()
    }
    #endif
}

private struct DayRenderPayload {
    let dayKey: String
    let records: [StickerRecord]
    let stickerDirectory: URL
}

private enum DayImageRenderer {
    static func render(payload: DayRenderPayload, size: CGSize = DayStackRenderSizing.exportSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            drawBackground(in: context, size: size)
            drawStickers(payload: payload, in: context, size: size)
            drawTitle(payload.dayKey, in: context, size: size)
        }
    }

    private static func drawBackground(in context: UIGraphicsImageRendererContext, size: CGSize) {
        if let background = UIImage(named: "TodayCanvasPaper") {
            background.draw(in: CGRect(origin: .zero, size: size))
        } else {
            UIColor(red: 1.0, green: 0.99, blue: 0.96, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    private static func drawStickers(payload: DayRenderPayload, in context: UIGraphicsImageRendererContext, size: CGSize) {
        for record in payload.records {
            let url = payload.stickerDirectory.appendingPathComponent(record.fileName)
            guard let image = UIImage(contentsOfFile: url.path) else { continue }

            let maxSide = size.width * 0.26 * CGFloat(record.scale)
            let ratio = maxSide / max(image.size.width, image.size.height)
            let drawSize = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
            let center = CGPoint(
                x: size.width * record.normalizedPosition.x,
                y: size.height * (1 - record.normalizedPosition.y)
            )
            let rect = CGRect(
                x: center.x - drawSize.width / 2,
                y: center.y - drawSize.height / 2,
                width: drawSize.width,
                height: drawSize.height
            )

            context.cgContext.saveGState()
            context.cgContext.translateBy(x: center.x, y: center.y)
            context.cgContext.rotate(by: -CGFloat(record.rotation))
            context.cgContext.translateBy(x: -center.x, y: -center.y)
            image.draw(in: rect)
            context.cgContext.restoreGState()
        }
    }

    private static func drawTitle(_ title: String, in context: UIGraphicsImageRendererContext, size: CGSize) {
        let displayTitle: String
        if let date = DayStackFormatters.dayKey.date(from: title) {
            displayTitle = DayStackFormatters.displayDate.string(from: date)
        } else {
            displayTitle = title
        }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 58, weight: .heavy),
            .foregroundColor: UIColor(red: 0.19, green: 0.16, blue: 0.19, alpha: 0.92)
        ]
        displayTitle.draw(at: CGPoint(x: 64, y: size.height - 132), withAttributes: attributes)
    }
}
