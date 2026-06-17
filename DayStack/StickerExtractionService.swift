import CoreImage
import CoreML
import Foundation
import UIKit
import Vision

enum StickerExtractionError: LocalizedError {
    case noImage
    case noModel
    case analysisFailed

    var errorDescription: String? {
        switch self {
        case .noImage: "이미지를 읽을 수 없습니다."
        case .noModel: "앱에 포함된 Core ML 모델을 찾을 수 없습니다."
        case .analysisFailed: "사진에서 스티커 후보를 찾지 못했습니다."
        }
    }
}

final class StickerExtractionService {
    private let yolo = YOLOSegmentationStickerExtractor()
    private let detr = DETRStickerExtractor()
    private let coreML = DeepLabStickerExtractor()
    private let vision = VisionForegroundStickerExtractor()
    private let adaptive = AdaptiveForegroundStickerExtractor()

    func extract(from image: UIImage) async throws -> [StickerCandidate] {
        let normalized = image.dayStackNormalized()
        try Task.checkCancellation()

        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-daystackPreferVision"),
           #available(iOS 17.0, *),
           let visionCandidates = try? await vision.extract(from: normalized),
           !visionCandidates.isEmpty {
            return postProcess(visionCandidates, imageSize: normalized.size)
        }
        try Task.checkCancellation()
        #endif

        let yoloTask = Task { () -> [StickerCandidate] in
            (try? await yolo.extract(from: normalized)) ?? []
        }
        let adaptiveTask = Task { () -> [StickerCandidate] in
            (try? await adaptive.extract(from: normalized)) ?? []
        }
        let visionTask = Task { () -> [StickerCandidate] in
            if #available(iOS 17.0, *) {
                return (try? await vision.extract(from: normalized)) ?? []
            }
            return []
        }

        let yoloCandidates = await yoloTask.value
        try Task.checkCancellation()
        let adaptiveCandidates = await adaptiveTask.value
        try Task.checkCancellation()
        let visionCandidates = await visionTask.value
        try Task.checkCancellation()

        debugCandidates("yolo", yoloCandidates)
        debugCandidates("adaptive", adaptiveCandidates)
        debugCandidates("vision", visionCandidates)

        var merged = mergeEnsemble(primary: yoloCandidates, secondary: adaptiveCandidates)
        merged = mergeEnsemble(primary: merged, secondary: visionCandidates)

        let minResultCount = 2
        if merged.count < minResultCount {
            let fallback = try await extractFallbacks(from: normalized)
            merged = mergeEnsemble(primary: merged, secondary: fallback)
        }

        let result = postProcess(merged, imageSize: normalized.size)
        debugCandidates("ensemble", result)

        guard !result.isEmpty else {
            return [DemoStickerFactory.makeFallbackSticker(from: normalized)]
        }
        return result
    }

    private func extractFallbacks(from image: UIImage) async throws -> [StickerCandidate] {
        try Task.checkCancellation()
        let detrCandidates = (try? await detr.extract(from: image)) ?? []
        try Task.checkCancellation()
        let coreMLCandidates = (try? await coreML.extract(from: image)) ?? []
        try Task.checkCancellation()

        debugCandidates("detr", detrCandidates)
        debugCandidates("deeplab", coreMLCandidates)

        var merged = mergeEnsemble(primary: detrCandidates, secondary: coreMLCandidates)
        return merged
    }

    private func postProcess(_ candidates: [StickerCandidate], imageSize: CGSize) -> [StickerCandidate] {
        let imageArea = imageSize.width * imageSize.height
        let filtered = candidates.filter { candidate in
            guard candidate.confidence >= 0.40 else { return false }
            guard let bounds = candidate.sourceBounds else { return true }
            let areaRatio = (bounds.width * bounds.height) / imageArea
            guard areaRatio >= 0.004 else { return false }
            guard areaRatio <= 0.45 else { return false }
            let aspectRatio = max(bounds.width, bounds.height) / max(1, min(bounds.width, bounds.height))
            guard aspectRatio <= 6.0 else { return false }
            return true
        }
        return Array(filtered.sorted { qualityScore($0) > qualityScore($1) }.prefix(8))
    }

    private func qualityScore(_ candidate: StickerCandidate) -> Double {
        let genericLabels: Set<String> = ["AI sticker", "sticker", "object", "thing"]
        let sourceWeight: Double = genericLabels.contains(candidate.label) ? 0.72 : 1.0

        let bounds = candidate.sourceBounds ?? CGRect(origin: .zero, size: CGSize(width: 100, height: 100))
        let area = bounds.width * bounds.height
        let areaBonus = min(0.10, Double(area) / 80_000.0)
        let centerBonus = centerProximityBonus(for: bounds)

        return candidate.confidence * sourceWeight + areaBonus + centerBonus
    }

    private func centerProximityBonus(for bounds: CGRect) -> Double {
        guard bounds.width > 0, bounds.height > 0 else { return 0 }
        let centerX = bounds.midX
        let centerY = bounds.midY
        let imageWidth = bounds.origin.x + bounds.width
        let imageHeight = bounds.origin.y + bounds.height
        let normalizedX = centerX / max(1, imageWidth)
        let normalizedY = centerY / max(1, imageHeight)
        let dx = abs(normalizedX - 0.5)
        let dy = abs(normalizedY - 0.5)
        let distance = hypot(dx, dy)
        return max(0, 0.06 - Double(distance) * 0.08)
    }

    private func debugCandidates(_ stage: String, _ candidates: [StickerCandidate]) {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-daystackDebugExtraction") else { return }
        let summary = candidates.enumerated().map { index, candidate in
            let bounds: String
            if let sourceBounds = candidate.sourceBounds {
                bounds = String(format: "{%.0f,%.0f,%.0f,%.0f}", sourceBounds.minX, sourceBounds.minY, sourceBounds.width, sourceBounds.height)
            } else {
                bounds = "nil"
            }
            return "\(index):\(candidate.label)/\(String(format: "%.2f", candidate.confidence))/\(bounds)"
        }.joined(separator: " | ")
        print("DayStackExtraction[\(stage)] \(candidates.count) \(summary)")
        guard
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
            let debugDirectory = try? prepareDebugDirectory(at: documents)
        else {
            return
        }
        let summaryURL = debugDirectory.appendingPathComponent("\(stage)-summary.txt")
        try? "DayStackExtraction[\(stage)] \(candidates.count) \(summary)\n".write(to: summaryURL, atomically: true, encoding: .utf8)
        for (index, candidate) in candidates.enumerated() {
            guard let data = candidate.image.pngData() else { continue }
            let safeLabel = candidate.label
                .replacingOccurrences(of: " ", with: "-")
                .replacingOccurrences(of: "/", with: "-")
            let fileName = "\(stage)-\(index)-\(safeLabel)-\(String(format: "%.2f", candidate.confidence)).png"
            try? data.write(to: debugDirectory.appendingPathComponent(fileName), options: .atomic)
        }
        #endif
    }

    #if DEBUG
    private func prepareDebugDirectory(at documents: URL) throws -> URL {
        let directory = documents.appendingPathComponent("daystack-debug-extraction", isDirectory: true)
        if !FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return directory
    }
    #endif

    private func mergeEnsemble(primary: [StickerCandidate], secondary: [StickerCandidate]) -> [StickerCandidate] {
        var merged = primary
        for candidate in secondary {
            guard let bounds = candidate.sourceBounds else {
                merged.append(candidate)
                continue
            }
            let overlappingIndex = merged.firstIndex { existing in
                guard let existingBounds = existing.sourceBounds else { return false }
                return bounds.iou(with: existingBounds) > 0.45
            }
            if let overlappingIndex {
                let existing = merged[overlappingIndex]
                if qualityScore(candidate) > qualityScore(existing) * 1.08 {
                    merged[overlappingIndex] = candidate
                }
            } else {
                merged.append(candidate)
            }
        }
        return merged
    }
}

final class DETRStickerExtractor {
    private let modelLock = NSLock()
    private var cachedModel: MLModel?

    private let labels = [
        "--", "person", "bicycle", "car", "motorcycle", "airplane", "bus", "train", "truck", "boat",
        "traffic light", "fire hydrant", "--", "stop sign", "parking meter", "bench", "bird", "cat", "dog", "horse",
        "sheep", "cow", "elephant", "bear", "zebra", "giraffe", "--", "backpack", "umbrella", "--",
        "--", "handbag", "tie", "suitcase", "frisbee", "skis", "snowboard", "sports ball", "kite", "baseball bat",
        "baseball glove", "skateboard", "surfboard", "tennis racket", "bottle", "--", "wine glass", "cup", "fork", "knife",
        "spoon", "bowl", "banana", "apple", "sandwich", "orange", "broccoli", "carrot", "hot dog", "pizza",
        "donut", "cake", "chair", "couch", "potted plant", "bed", "--", "dining table", "--", "--",
        "toilet", "--", "tv", "laptop", "mouse", "remote", "keyboard", "cell phone", "microwave", "oven",
        "toaster", "sink", "refrigerator", "--", "book", "clock", "vase", "scissors", "teddy bear", "hair drier",
        "toothbrush", "--", "banner", "blanket", "--", "bridge", "--", "--", "--", "--",
        "cardboard", "--", "--", "--", "--", "--", "--", "counter", "--", "curtain",
        "--", "--", "door", "--", "--", "--", "--", "--", "floor (wood)", "flower",
        "--", "--", "fruit", "--", "--", "gravel", "--", "--", "house", "--",
        "light", "--", "--", "mirror", "--", "--", "--", "--", "net", "--",
        "--", "pillow", "--", "--", "platform", "playingfield", "--", "railroad", "river", "road",
        "--", "roof", "--", "--", "sand", "sea", "shelf", "--", "--", "snow",
        "--", "stairs", "--", "--", "--", "--", "tent", "--", "towel", "--",
        "--", "wall (brick)", "--", "--", "--", "wall (stone)", "wall (tile)", "wall (wood)", "water (other)", "--",
        "window (blind)", "window (other)", "--", "--", "tree", "fence", "ceiling", "sky (other)", "cabinet", "table",
        "floor (other)", "pavement", "mountain", "grass", "dirt", "paper", "food (other)", "building (other)", "rock", "wall (other)",
        "rug"
    ]

    private let ignoredLabels: Set<String> = [
        "--", "banner", "blanket", "bridge", "cabinet", "ceiling", "counter", "curtain", "dining table", "dirt",
        "door", "fence", "floor (other)", "floor (wood)", "grass", "gravel", "house", "light", "mirror", "mountain",
        "net", "paper", "pavement", "platform", "playingfield", "railroad", "river", "road", "rock", "roof",
        "rug", "sand", "sea", "shelf", "sky (other)", "snow", "stairs", "table", "tent", "towel",
        "wall (brick)", "wall (other)", "wall (stone)", "wall (tile)", "wall (wood)", "water (other)", "window (blind)", "window (other)",
        "bicycle", "car", "motorcycle", "airplane", "bus", "train", "truck", "boat", "traffic light", "fire hydrant",
        "stop sign", "parking meter", "bench", "chair", "couch", "bed", "toilet", "tv", "laptop", "microwave",
        "oven", "toaster", "sink", "refrigerator", "clock"
    ]

    func extract(from image: UIImage) async throws -> [StickerCandidate] {
        try await Task.detached(priority: .userInitiated) {
            try self.extractSynchronously(from: image)
        }.value
    }

    private func extractSynchronously(from image: UIImage) throws -> [StickerCandidate] {
        let model = try loadModel()
        guard let pixelBuffer = image.dayStackPixelBuffer(width: 448, height: 448) else {
            throw StickerExtractionError.noImage
        }

        let input = try MLDictionaryFeatureProvider(dictionary: [
            "image": MLFeatureValue(pixelBuffer: pixelBuffer)
        ])
        let output = try model.prediction(from: input)
        guard let semantic = output.featureValue(for: "semanticPredictions")?.multiArrayValue else {
            throw StickerExtractionError.analysisFailed
        }

        let width = 448
        let height = 448
        let map = readClassMap(semantic, width: width, height: height)
        let components = connectedComponents(classMap: map, width: width, height: height)

        return components.prefix(8).compactMap { component in
            let label = labels.indices.contains(component.classID) ? labels[component.classID] : "sticker"
            guard !ignoredLabels.contains(label) else { return nil }

            let crop = component.cropRect(in: image.dayStackPixelSize, mapWidth: width, mapHeight: height)
            let areaRatio = (crop.width * crop.height) / (image.dayStackPixelSize.width * image.dayStackPixelSize.height)
            guard areaRatio >= 0.004, areaRatio <= 0.45 else { return nil }
            let aspectRatio = max(crop.width, crop.height) / max(1, min(crop.width, crop.height))
            guard aspectRatio <= 6.0 else { return nil }

            guard
                let mask = component.maskImage(),
                let sticker = StickerRenderer.renderSticker(source: image, cropRect: crop, mask: mask, label: label)
            else {
                return nil
            }
            return StickerCandidate(label: label, confidence: min(0.98, Double(component.pixelCount) / 12_000), image: sticker, sourceBounds: crop)
        }
    }

    private func loadModel() throws -> MLModel {
        modelLock.lock()
        defer { modelLock.unlock() }
        if let cachedModel {
            return cachedModel
        }
        guard let modelURL = Bundle.main.url(forResource: "DETRResnet50SemanticSegmentationF16P8", withExtension: "mlmodelc") else {
            throw StickerExtractionError.noModel
        }
        let model = try MLModel(contentsOf: modelURL)
        cachedModel = model
        return model
    }

    private func readClassMap(_ array: MLMultiArray, width: Int, height: Int) -> [Int] {
        let shape = array.shape.map(\.intValue)
        let strides = array.strides.map(\.intValue)
        var values = [Int](repeating: 0, count: width * height)

        for y in 0..<height {
            for x in 0..<width {
                let offset: Int
                if shape.count >= 2 {
                    offset = y * strides[shape.count - 2] + x * strides[shape.count - 1]
                } else {
                    offset = y * width + x
                }
                values[y * width + x] = intValue(array: array, offset: offset)
            }
        }
        return values
    }

    private func intValue(array: MLMultiArray, offset: Int) -> Int {
        switch array.dataType {
        case .int32:
            return Int(array.dataPointer.bindMemory(to: Int32.self, capacity: array.count)[offset])
        case .float32:
            return Int(array.dataPointer.bindMemory(to: Float.self, capacity: array.count)[offset])
        case .double:
            return Int(array.dataPointer.bindMemory(to: Double.self, capacity: array.count)[offset])
        default:
            return array[[NSNumber(value: offset)]].intValue
        }
    }

    private func connectedComponents(classMap: [Int], width: Int, height: Int) -> [SegmentationComponent] {
        var visited = [Bool](repeating: false, count: width * height)
        var components: [SegmentationComponent] = []
        let minimumArea = 180
        let maximumArea = Int(Double(width * height) * 0.38)

        for y in 0..<height {
            for x in 0..<width {
                let startIndex = y * width + x
                let classID = classMap[startIndex]
                guard classID != 0, !visited[startIndex] else { continue }
                let label = labels.indices.contains(classID) ? labels[classID] : "--"
                guard !ignoredLabels.contains(label) else { continue }

                var queue = [(x, y)]
                var cursor = 0
                visited[startIndex] = true
                var pixels: [(Int, Int)] = []
                var minX = x
                var maxX = x
                var minY = y
                var maxY = y

                while cursor < queue.count {
                    let (cx, cy) = queue[cursor]
                    cursor += 1
                    pixels.append((cx, cy))
                    minX = min(minX, cx)
                    maxX = max(maxX, cx)
                    minY = min(minY, cy)
                    maxY = max(maxY, cy)

                    for (nx, ny) in [(cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)] where nx >= 0 && nx < width && ny >= 0 && ny < height {
                        let nextIndex = ny * width + nx
                        guard !visited[nextIndex], classMap[nextIndex] == classID else { continue }
                        visited[nextIndex] = true
                        queue.append((nx, ny))
                    }
                }

                guard pixels.count >= minimumArea, pixels.count <= maximumArea else { continue }
                components.append(
                    SegmentationComponent(
                        classID: classID,
                        minX: minX,
                        minY: minY,
                        maxX: maxX,
                        maxY: maxY,
                        pixels: pixels
                    )
                )
            }
        }

        return components.sorted { $0.pixelCount > $1.pixelCount }
    }
}

final class DeepLabStickerExtractor {
    private let modelLock = NSLock()
    private var cachedModel: MLModel?

    private let labels = [
        "background", "aeroplane", "bicycle", "bird", "boat", "bottle", "bus", "car", "cat", "chair",
        "cow", "dining table", "dog", "horse", "motorbike", "person", "potted plant", "sheep", "sofa", "train", "tv"
    ]

    private let ignoredLabels: Set<String> = [
        "background", "aeroplane", "bus", "car", "chair", "cow", "dining table", "horse", "motorbike",
        "person", "sheep", "sofa", "train", "tv"
    ]

    func extract(from image: UIImage) async throws -> [StickerCandidate] {
        try await Task.detached(priority: .userInitiated) {
            try self.extractSynchronously(from: image)
        }.value
    }

    private func extractSynchronously(from image: UIImage) throws -> [StickerCandidate] {
        let model = try loadModel()
        guard let pixelBuffer = image.dayStackPixelBuffer(width: 513, height: 513) else {
            throw StickerExtractionError.noImage
        }

        let input = try MLDictionaryFeatureProvider(dictionary: [
            "image": MLFeatureValue(pixelBuffer: pixelBuffer)
        ])
        let output = try model.prediction(from: input)
        guard let semantic = output.featureValue(for: "semanticPredictions")?.multiArrayValue else {
            throw StickerExtractionError.analysisFailed
        }

        let width = 513
        let height = 513
        let map = readClassMap(semantic, width: width, height: height)
        let components = connectedComponents(classMap: map, width: width, height: height)

        return components.prefix(8).compactMap { component in
            let label = labels.indices.contains(component.classID) ? labels[component.classID] : "sticker"
            guard !ignoredLabels.contains(label) else { return nil }
            let crop = component.cropRect(in: image.dayStackPixelSize, mapWidth: width, mapHeight: height)
            guard
                let mask = component.maskImage(),
                let sticker = StickerRenderer.renderSticker(source: image, cropRect: crop, mask: mask, label: label)
            else {
                return nil
            }
            return StickerCandidate(label: label, confidence: min(0.99, Double(component.pixelCount) / 18_000), image: sticker, sourceBounds: crop)
        }
    }

    private func loadModel() throws -> MLModel {
        modelLock.lock()
        defer { modelLock.unlock() }
        if let cachedModel {
            return cachedModel
        }
        guard let modelURL = Bundle.main.url(forResource: "DeepLabV3", withExtension: "mlmodelc") else {
            throw StickerExtractionError.noModel
        }
        let model = try MLModel(contentsOf: modelURL)
        cachedModel = model
        return model
    }

    private func readClassMap(_ array: MLMultiArray, width: Int, height: Int) -> [Int] {
        let shape = array.shape.map(\.intValue)
        let strides = array.strides.map(\.intValue)
        var values = [Int](repeating: 0, count: width * height)

        for y in 0..<height {
            for x in 0..<width {
                let offset: Int
                if shape.count >= 2 {
                    offset = y * strides[shape.count - 2] + x * strides[shape.count - 1]
                } else {
                    offset = y * width + x
                }
                values[y * width + x] = intValue(array: array, offset: offset)
            }
        }
        return values
    }

    private func intValue(array: MLMultiArray, offset: Int) -> Int {
        switch array.dataType {
        case .int32:
            return Int(array.dataPointer.bindMemory(to: Int32.self, capacity: array.count)[offset])
        case .float32:
            return Int(array.dataPointer.bindMemory(to: Float.self, capacity: array.count)[offset])
        case .double:
            return Int(array.dataPointer.bindMemory(to: Double.self, capacity: array.count)[offset])
        default:
            return array[[NSNumber(value: offset)]].intValue
        }
    }

    private func connectedComponents(classMap: [Int], width: Int, height: Int) -> [SegmentationComponent] {
        var visited = [Bool](repeating: false, count: width * height)
        var components: [SegmentationComponent] = []
        let minimumArea = 900

        for y in 0..<height {
            for x in 0..<width {
                let startIndex = y * width + x
                let classID = classMap[startIndex]
                guard classID != 0, !visited[startIndex] else { continue }

                var queue = [(x, y)]
                var cursor = 0
                visited[startIndex] = true
                var pixels: [(Int, Int)] = []
                var minX = x
                var maxX = x
                var minY = y
                var maxY = y

                while cursor < queue.count {
                    let (cx, cy) = queue[cursor]
                    cursor += 1
                    pixels.append((cx, cy))
                    minX = min(minX, cx)
                    maxX = max(maxX, cx)
                    minY = min(minY, cy)
                    maxY = max(maxY, cy)

                    for (nx, ny) in [(cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)] where nx >= 0 && nx < width && ny >= 0 && ny < height {
                        let nextIndex = ny * width + nx
                        guard !visited[nextIndex], classMap[nextIndex] == classID else { continue }
                        visited[nextIndex] = true
                        queue.append((nx, ny))
                    }
                }

                guard pixels.count >= minimumArea else { continue }
                components.append(
                    SegmentationComponent(
                        classID: classID,
                        minX: minX,
                        minY: minY,
                        maxX: maxX,
                        maxY: maxY,
                        pixels: pixels
                    )
                )
            }
        }

        return components.sorted { $0.pixelCount > $1.pixelCount }
    }
}

struct SegmentationComponent {
    let classID: Int
    let minX: Int
    let minY: Int
    let maxX: Int
    let maxY: Int
    let pixels: [(Int, Int)]

    var pixelCount: Int { pixels.count }
    var width: Int { maxX - minX + 1 }
    var height: Int { maxY - minY + 1 }

    func cropRect(in imageSize: CGSize, mapWidth: Int, mapHeight: Int) -> CGRect {
        let scaleX = imageSize.width / CGFloat(mapWidth)
        let scaleY = imageSize.height / CGFloat(mapHeight)
        return CGRect(
            x: CGFloat(minX) * scaleX,
            y: CGFloat(minY) * scaleY,
            width: CGFloat(width) * scaleX,
            height: CGFloat(height) * scaleY
        )
    }

    func maskImage() -> CGImage? {
        var local = [Bool](repeating: false, count: width * height)
        for (x, y) in pixels {
            local[(y - minY) * width + (x - minX)] = true
        }

        return StickerRenderer.maskImage(width: width, height: height) { x, y in
            local[y * width + x] ? 255 : 0
        }
    }
}

@available(iOS 17.0, *)
final class VisionForegroundStickerExtractor {
    private let ciContext = CIContext(options: nil)

    func extract(from image: UIImage) async throws -> [StickerCandidate] {
        try await Task.detached(priority: .userInitiated) {
            try self.extractSynchronously(from: image)
        }.value
    }

    private func extractSynchronously(from image: UIImage) throws -> [StickerCandidate] {
        guard let cgImage = image.cgImage else { throw StickerExtractionError.noImage }

        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: CGImagePropertyOrientation(image.imageOrientation))
        try handler.perform([request])

        guard let observation = request.results?.first else {
            throw StickerExtractionError.analysisFailed
        }

        let imageRect = CGRect(origin: .zero, size: image.dayStackPixelSize)
        var candidates: [StickerCandidate] = []
        for instance in observation.allInstances.prefix(8) {
            let instances = IndexSet(integer: instance)
            let pixelBuffer = try observation.generateScaledMaskForImage(forInstances: instances, from: handler)
            let maskCI = CIImage(cvPixelBuffer: pixelBuffer)
            guard let fullMask = ciContext.createCGImage(maskCI, from: maskCI.extent) else { continue }

            let minimumArea = max(240, Int(Double(fullMask.width * fullMask.height) * 0.0025))
            let components = StickerRenderer.alphaComponents(mask: fullMask, threshold: 18, minimumArea: minimumArea)

            if components.count > 1 {
                for component in components.prefix(8) {
                    let crop = component.bounds.integral.intersection(imageRect)
                    guard crop.width > 12, crop.height > 12 else { continue }
                    let aspectRatio = max(crop.width, crop.height) / max(1, min(crop.width, crop.height))
                    guard aspectRatio <= 6.0 else { continue }
                    guard let sticker = StickerRenderer.renderSticker(source: image, cropRect: crop, mask: component.mask) else { continue }
                    let score = 0.78 + min(0.12, Double(component.pixelCount) / 40_000.0)
                    candidates.append(StickerCandidate(label: "AI sticker", confidence: score, image: sticker, sourceBounds: crop))
                }
                continue
            }

            guard let bounds = StickerRenderer.alphaBoundingBox(mask: fullMask) else { continue }
            let crop = bounds.integral.intersection(imageRect)
            guard crop.width > 12, crop.height > 12 else { continue }
            let aspectRatio = max(crop.width, crop.height) / max(1, min(crop.width, crop.height))
            guard aspectRatio <= 6.0 else { continue }
            guard let croppedMask = fullMask.cropping(to: crop) else { continue }
            guard let sticker = StickerRenderer.renderSticker(source: image, cropRect: crop, mask: croppedMask) else { continue }
            candidates.append(StickerCandidate(label: "AI sticker", confidence: 0.82, image: sticker, sourceBounds: crop))
        }

        return candidates
    }
}
