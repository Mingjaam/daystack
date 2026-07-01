import CoreImage
import CoreML
import UIKit
import Vision

enum ManualStickerSelectionError: LocalizedError {
    case noImage
    case noModel
    case noMask

    var errorDescription: String? {
        switch self {
        case .noImage:
            "이미지를 읽을 수 없습니다."
        case .noModel:
            "수동 선택 모델을 불러오지 못했습니다."
        case .noMask:
            "터치한 물체를 찾지 못했습니다."
        }
    }
}

final class ManualStickerSelectionService {
    private let sam = SAMPointStickerExtractor()
    private let adaptive = AdaptivePointStickerExtractor()

    func extract(from image: UIImage, point: CGPoint) async throws -> StickerCandidate {
        do {
            let candidate = try await sam.extract(from: image, point: point)
            return candidate
        } catch {
            Self.debugLog("SAM failed: \(error.localizedDescription)")
        }

        if #available(iOS 17.0, *) {
            do {
                return try await VisionPointStickerExtractor().extract(from: image, point: point)
            } catch {
                Self.debugLog("Vision foreground fallback failed: \(error.localizedDescription)")
            }
        }

        do {
            return try await adaptive.extract(from: image, point: point)
        } catch {
            Self.debugLog("Adaptive point fallback failed: \(error.localizedDescription)")
        }

        throw ManualStickerSelectionError.noMask
    }

    private static func debugLog(_ message: String) {
        #if DEBUG
        print("DayStackManualSelection: \(message)")
        #endif
    }
}

private final class SAMPointStickerExtractor {
    private enum ModelName {
        static let imageEncoder = "SAM2_1TinyImageEncoderFLOAT16"
        static let promptEncoder = "SAM2_1TinyPromptEncoderFLOAT16"
        static let maskDecoder = "SAM2_1TinyMaskDecoderFLOAT16"
    }

    private let modelLock = NSLock()
    private var cachedImageEncoder: MLModel?
    private var cachedPromptEncoder: MLModel?
    private var cachedMaskDecoder: MLModel?
    private var cachedComputeUnits: MLComputeUnits?

    func extract(from image: UIImage, point: CGPoint) async throws -> StickerCandidate {
        try await Task.detached(priority: .userInitiated) {
            do {
                return try self.extractSynchronously(from: image, point: point, computeUnits: .cpuAndGPU)
            } catch {
                Self.debugLog("Accelerated SAM failed: \(error.localizedDescription). Retrying with CPU only.")
                return try self.extractSynchronously(from: image, point: point, computeUnits: .cpuOnly)
            }
        }.value
    }

    private func extractSynchronously(from image: UIImage, point: CGPoint, computeUnits: MLComputeUnits) throws -> StickerCandidate {
        let normalized = image.dayStackNormalized()
        let pixelSize = normalized.dayStackPixelSize
        guard pixelSize.width > 8, pixelSize.height > 8 else { throw ManualStickerSelectionError.noImage }
        let pixelBuffer = try samPixelBuffer(from: normalized)

        let clampedPoint = CGPoint(
            x: min(max(0, point.x), pixelSize.width - 1),
            y: min(max(0, point.y), pixelSize.height - 1)
        )

        let imageEncoder = try loadModel(named: ModelName.imageEncoder, cache: \.cachedImageEncoder, computeUnits: computeUnits)
        let promptEncoder = try loadModel(named: ModelName.promptEncoder, cache: \.cachedPromptEncoder, computeUnits: computeUnits)
        let maskDecoder = try loadModel(named: ModelName.maskDecoder, cache: \.cachedMaskDecoder, computeUnits: computeUnits)

        let imageInput = try MLDictionaryFeatureProvider(dictionary: [
            "image": MLFeatureValue(pixelBuffer: pixelBuffer)
        ])
        let imageOutput = try prediction(stage: "image encoder") {
            try imageEncoder.prediction(from: imageInput)
        }
        guard
            let imageEmbedding = imageOutput.featureValue(for: "image_embedding")?.multiArrayValue,
            let featsS0 = imageOutput.featureValue(for: "feats_s0")?.multiArrayValue,
            let featsS1 = imageOutput.featureValue(for: "feats_s1")?.multiArrayValue
        else {
            throw ManualStickerSelectionError.noMask
        }

        let points = try MLMultiArray(shape: [1, 1, 2], dataType: .float16)
        let labels = try MLMultiArray(shape: [1, 1], dataType: .float16)
        let modelPointX = Float(clampedPoint.x / pixelSize.width * 1024)
        let modelPointY = Float(clampedPoint.y / pixelSize.height * 1024)
        MultiArrayFloat.set(points, indexes: [0, 0, 0], value: modelPointX)
        MultiArrayFloat.set(points, indexes: [0, 0, 1], value: modelPointY)
        MultiArrayFloat.set(labels, indexes: [0, 0], value: 1)

        let promptInput = try MLDictionaryFeatureProvider(dictionary: [
            "points": MLFeatureValue(multiArray: points),
            "labels": MLFeatureValue(multiArray: labels)
        ])
        let promptOutput = try prediction(stage: "prompt encoder") {
            try promptEncoder.prediction(from: promptInput)
        }
        guard
            let sparseEmbedding = promptOutput.featureValue(for: "sparse_embeddings")?.multiArrayValue,
            let denseEmbedding = promptOutput.featureValue(for: "dense_embeddings")?.multiArrayValue
        else {
            throw ManualStickerSelectionError.noMask
        }

        let maskInput = try MLDictionaryFeatureProvider(dictionary: [
            "image_embedding": MLFeatureValue(multiArray: imageEmbedding),
            "sparse_embedding": MLFeatureValue(multiArray: sparseEmbedding),
            "dense_embedding": MLFeatureValue(multiArray: denseEmbedding),
            "feats_s0": MLFeatureValue(multiArray: featsS0),
            "feats_s1": MLFeatureValue(multiArray: featsS1)
        ])
        let maskOutput = try prediction(stage: "mask decoder") {
            try maskDecoder.prediction(from: maskInput)
        }
        guard
            let lowResMasks = maskOutput.featureValue(for: "low_res_masks")?.multiArrayValue,
            let scores = maskOutput.featureValue(for: "scores")?.multiArrayValue
        else {
            throw ManualStickerSelectionError.noMask
        }

        return try bestCandidate(
            from: lowResMasks,
            scores: scores,
            image: normalized,
            point: clampedPoint,
            pixelSize: pixelSize
        )
    }

    private func bestCandidate(
        from lowResMasks: MLMultiArray,
        scores: MLMultiArray,
        image: UIImage,
        point: CGPoint,
        pixelSize: CGSize
    ) throws -> StickerCandidate {
        var best: (candidate: StickerCandidate, ranking: Double)?
        for maskIndex in 0..<3 {
            let candidate = candidate(
                from: lowResMasks,
                scores: scores,
                maskIndex: maskIndex,
                image: image,
                point: point,
                pixelSize: pixelSize
            )
            guard let candidate else {
                continue
            }

            if best == nil || candidate.ranking > best!.ranking {
                best = candidate
            }
        }

        guard let best else { throw ManualStickerSelectionError.noMask }
        return best.candidate
    }

    private func candidate(
        from lowResMasks: MLMultiArray,
        scores: MLMultiArray,
        maskIndex: Int,
        image: UIImage,
        point: CGPoint,
        pixelSize: CGSize
    ) -> (candidate: StickerCandidate, ranking: Double)? {
        let width = 256
        let height = 256
        var values = [Float](repeating: 0, count: width * height)
        var minValue = Float.greatestFiniteMagnitude
        var maxValue = -Float.greatestFiniteMagnitude

        for y in 0..<height {
            for x in 0..<width {
                let value = MultiArrayFloat.value(lowResMasks, indexes: [0, maskIndex, y, x])
                values[y * width + x] = value
                minValue = min(minValue, value)
                maxValue = max(maxValue, value)
            }
        }

        let range = maxValue - minValue
        guard range > 0.0001 else {
            Self.debugLog(
                String(
                    format: "mask %d empty/flat score=%.3f min=%.3f max=%.3f compute=%@",
                    maskIndex,
                    Double(MultiArrayFloat.value(scores, indexes: [0, maskIndex])),
                    Double(minValue),
                    Double(maxValue),
                    String(describing: lowResMasks.dataType)
                )
            )
            return nil
        }
        let thresholds: [Float]
        if minValue >= -0.001, maxValue <= 1.05 {
            thresholds = uniqueThresholds([0.5, 0.42, 0.34, minValue + range * 0.62, minValue + range * 0.50])
        } else {
            thresholds = uniqueThresholds([0.0, 0.25, -0.25, -0.50, minValue + range * 0.62, minValue + range * 0.50, maxValue - range * 0.18])
        }

        let tapX = min(max(0, Int((point.x / pixelSize.width * CGFloat(width)).rounded(.down))), width - 1)
        let tapY = min(max(0, Int((point.y / pixelSize.height * CGFloat(height)).rounded(.down))), height - 1)
        let decoderScore = Double(MultiArrayFloat.value(scores, indexes: [0, maskIndex]))

        var bestSelection: LowResMaskSelection?
        for threshold in thresholds {
            let mask = values.map { $0 > threshold }
            guard let selection = LowResMaskSelector.select(mask: mask, width: width, height: height, tapX: tapX, tapY: tapY) else {
                continue
            }
            if bestSelection == nil || selection.ranking > bestSelection!.ranking {
                bestSelection = selection
            }
        }

        if bestSelection == nil {
            Self.debugLog(
                String(
                    format: "mask %d rejected score=%.3f min=%.3f max=%.3f tap={%d,%d}",
                    maskIndex,
                    decoderScore,
                    Double(minValue),
                    Double(maxValue),
                    tapX,
                    tapY
                )
            )
        }

        guard let selection = bestSelection ?? strongestSelection(values: values, width: width, height: height, tapX: tapX, tapY: tapY) else {
            return nil
        }
        let crop = selection.boundsInImage(pixelSize: pixelSize, maskWidth: width, maskHeight: height)
            .intersection(CGRect(origin: .zero, size: pixelSize))
        guard crop.width > 10, crop.height > 10 else { return nil }

        let local = selection.localMask()
        guard let maskImage = StickerRenderer.maskImage(width: selection.localWidth, height: selection.localHeight, alphaProvider: { x, y in
            local[y * selection.localWidth + x] ? 255 : 0
        }) else {
            return nil
        }

        guard let sticker = StickerRenderer.renderSticker(source: image, cropRect: crop, mask: maskImage) else {
            return nil
        }

        let ranking = decoderScore + selection.ranking
        let candidate = StickerCandidate(
            label: "",
            confidence: min(0.99, max(0.72, ranking / 3.2)),
            image: sticker,
            sourceBounds: crop
        )
        return (candidate, ranking)
    }

    private func uniqueThresholds(_ values: [Float]) -> [Float] {
        var result: [Float] = []
        for value in values where value.isFinite {
            guard !result.contains(where: { abs($0 - value) < 0.001 }) else { continue }
            result.append(value)
        }
        return result
    }

    private func strongestSelection(values: [Float], width: Int, height: Int, tapX: Int, tapY: Int) -> LowResMaskSelection? {
        guard let minValue = values.min(),
              let maxValue = values.max(),
              maxValue.isFinite,
              maxValue - minValue > 0.0001
        else { return nil }
        let thresholds: [Float] = [
            maxValue - 0.08,
            maxValue - 0.18,
            maxValue - 0.35
        ]
        for threshold in thresholds {
            let mask = values.map { $0 >= threshold }
            if let selection = LowResMaskSelector.select(mask: mask, width: width, height: height, tapX: tapX, tapY: tapY, allowLargeTapComponent: true) {
                return selection
            }
        }
        return nil
    }

    private func loadModel(
        named name: String,
        cache keyPath: ReferenceWritableKeyPath<SAMPointStickerExtractor, MLModel?>,
        computeUnits: MLComputeUnits
    ) throws -> MLModel {
        modelLock.lock()
        defer { modelLock.unlock() }
        if cachedComputeUnits != computeUnits {
            cachedImageEncoder = nil
            cachedPromptEncoder = nil
            cachedMaskDecoder = nil
            cachedComputeUnits = computeUnits
        }
        if let cached = self[keyPath: keyPath] {
            return cached
        }
        guard let url = Bundle.main.url(forResource: name, withExtension: "mlmodelc") else {
            throw ManualStickerSelectionError.noModel
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        let model = try MLModel(contentsOf: url, configuration: configuration)
        self[keyPath: keyPath] = model
        return model
    }

    private func samPixelBuffer(from image: UIImage) throws -> CVPixelBuffer {
        guard let cgImage = image.cgImage else { throw ManualStickerSelectionError.noImage }
        let feature = try MLFeatureValue(
            cgImage: cgImage,
            pixelsWide: 1024,
            pixelsHigh: 1024,
            pixelFormatType: kCVPixelFormatType_32ARGB,
            options: nil
        )
        guard let pixelBuffer = feature.imageBufferValue else {
            throw ManualStickerSelectionError.noImage
        }
        return pixelBuffer
    }

    private func prediction(stage: String, _ work: () throws -> MLFeatureProvider) throws -> MLFeatureProvider {
        do {
            return try work()
        } catch {
            throw ManualSAMStageError(stage: stage, underlying: error)
        }
    }

    private static func debugLog(_ message: String) {
        #if DEBUG
        print("DayStackSAM: \(message)")
        #endif
    }
}

private final class AdaptivePointStickerExtractor {
    private let extractor = AdaptiveForegroundStickerExtractor()

    func extract(from image: UIImage, point: CGPoint) async throws -> StickerCandidate {
        let candidates = try await extractor.extract(from: image)
        let pixelSize = image.dayStackPixelSize
        let maxDistance = max(90, max(pixelSize.width, pixelSize.height) * 0.18)

        let ranked = candidates.compactMap { candidate -> (candidate: StickerCandidate, score: Double)? in
            guard let bounds = candidate.sourceBounds else { return nil }
            let areaRatio = Double((bounds.width * bounds.height) / max(1, pixelSize.width * pixelSize.height))
            guard areaRatio <= 0.48 else { return nil }
            guard bounds.width < pixelSize.width * 0.92 || bounds.height < pixelSize.height * 0.92 else { return nil }
            let expanded = bounds.insetBy(dx: -16, dy: -16)
            let containsTap = expanded.contains(point)
            let dx = max(bounds.minX - point.x, 0, point.x - bounds.maxX)
            let dy = max(bounds.minY - point.y, 0, point.y - bounds.maxY)
            let distance = hypot(dx, dy)
            guard containsTap || distance <= maxDistance else { return nil }

            var resolved = candidate
            resolved.label = ""
            let proximity = containsTap ? 1.0 : max(0, 1.0 - Double(distance / maxDistance))
            let score = proximity * 1.5 + candidate.confidence + min(0.2, areaRatio)
            return (resolved, score)
        }

        guard let best = ranked.max(by: { $0.score < $1.score }) else {
            throw ManualStickerSelectionError.noMask
        }
        return best.candidate
    }
}

private struct ManualSAMStageError: LocalizedError {
    let stage: String
    let underlying: Error

    var errorDescription: String? {
        "SAM \(stage) failed: \(underlying.localizedDescription)"
    }
}

@available(iOS 17.0, *)
private final class VisionPointStickerExtractor {
    private let ciContext = CIContext(options: nil)

    func extract(from image: UIImage, point: CGPoint) async throws -> StickerCandidate {
        try await Task.detached(priority: .userInitiated) {
            try self.extractSynchronously(from: image, point: point)
        }.value
    }

    private func extractSynchronously(from image: UIImage, point: CGPoint) throws -> StickerCandidate {
        guard let cgImage = image.cgImage else { throw ManualStickerSelectionError.noImage }

        let request = VNGenerateForegroundInstanceMaskRequest()
        request.usesCPUOnly = true
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: CGImagePropertyOrientation(image.imageOrientation))
        try handler.perform([request])
        guard let observation = request.results?.first else {
            throw ManualStickerSelectionError.noMask
        }

        let pixelSize = image.dayStackPixelSize
        var best: (candidate: StickerCandidate, ranking: Double)?
        for instance in observation.allInstances.prefix(8) {
            let pixelBuffer = try observation.generateScaledMaskForImage(forInstances: IndexSet(integer: instance), from: handler)
            let maskCI = CIImage(cvPixelBuffer: pixelBuffer)
            guard let fullMask = ciContext.createCGImage(maskCI, from: maskCI.extent) else { continue }
            let maskPoint = CGPoint(
                x: point.x / pixelSize.width * CGFloat(fullMask.width),
                y: point.y / pixelSize.height * CGFloat(fullMask.height)
            )
            let components = StickerRenderer.alphaComponents(mask: fullMask, threshold: 18, minimumArea: 96)
            for component in components {
                guard let candidate = candidate(from: component, image: image, pixelSize: pixelSize, maskPoint: maskPoint, maskSize: CGSize(width: fullMask.width, height: fullMask.height)) else {
                    continue
                }
                if best == nil || candidate.ranking > best!.ranking {
                    best = candidate
                }
            }
        }

        guard let best else { throw ManualStickerSelectionError.noMask }
        return best.candidate
    }

    private func candidate(
        from component: StickerRenderer.AlphaMaskComponent,
        image: UIImage,
        pixelSize: CGSize,
        maskPoint: CGPoint,
        maskSize: CGSize
    ) -> (candidate: StickerCandidate, ranking: Double)? {
        let bounds = component.bounds
        let contains = bounds.contains(maskPoint)
        let dx = max(bounds.minX - maskPoint.x, 0, maskPoint.x - bounds.maxX)
        let dy = max(bounds.minY - maskPoint.y, 0, maskPoint.y - bounds.maxY)
        let distance = hypot(dx, dy)
        let scaleX = pixelSize.width / maskSize.width
        let scaleY = pixelSize.height / maskSize.height
        let crop = CGRect(
            x: bounds.minX * scaleX,
            y: bounds.minY * scaleY,
            width: bounds.width * scaleX,
            height: bounds.height * scaleY
        ).intersection(CGRect(origin: .zero, size: pixelSize))
        guard crop.width > 10, crop.height > 10 else { return nil }
        guard let sticker = StickerRenderer.renderSticker(source: image, cropRect: crop, mask: component.mask) else { return nil }
        let ranking = (contains ? 2.0 : max(0, 0.55 - Double(distance / 80))) + min(0.3, Double(component.pixelCount) / 80_000)
        return (
            StickerCandidate(label: "", confidence: min(0.95, 0.74 + ranking * 0.08), image: sticker, sourceBounds: crop),
            ranking
        )
    }
}

private struct LowResMaskSelection {
    let minX: Int
    let minY: Int
    let maxX: Int
    let maxY: Int
    let pixels: [Int]
    let width: Int
    let height: Int
    let containsTap: Bool
    let distance: Double

    var localWidth: Int { maxX - minX + 1 }
    var localHeight: Int { maxY - minY + 1 }

    var ranking: Double {
        let areaBonus = min(0.35, Double(pixels.count) / 20_000)
        let tapBonus = containsTap ? 2.0 : max(0, 0.65 - distance / 80)
        return tapBonus + areaBonus
    }

    func localMask() -> [Bool] {
        var local = [Bool](repeating: false, count: localWidth * localHeight)
        for index in pixels {
            let x = index % width
            let y = index / width
            local[(y - minY) * localWidth + (x - minX)] = true
        }
        return local
    }

    func boundsInImage(pixelSize: CGSize, maskWidth: Int, maskHeight: Int) -> CGRect {
        CGRect(
            x: CGFloat(minX) / CGFloat(maskWidth) * pixelSize.width,
            y: CGFloat(minY) / CGFloat(maskHeight) * pixelSize.height,
            width: CGFloat(localWidth) / CGFloat(maskWidth) * pixelSize.width,
            height: CGFloat(localHeight) / CGFloat(maskHeight) * pixelSize.height
        )
    }
}

private enum LowResMaskSelector {
    static func select(
        mask: [Bool],
        width: Int,
        height: Int,
        tapX: Int,
        tapY: Int,
        allowLargeTapComponent: Bool = true
    ) -> LowResMaskSelection? {
        guard mask.count == width * height else { return nil }
        var visited = [Bool](repeating: false, count: mask.count)
        var selections: [LowResMaskSelection] = []
        let minimumArea = 24
        let softMaximumArea = Int(Double(width * height) * 0.86)

        for y in 0..<height {
            for x in 0..<width {
                let start = y * width + x
                guard mask[start], !visited[start] else { continue }

                var queue = [start]
                var cursor = 0
                visited[start] = true
                var pixels: [Int] = []
                var minX = x
                var maxX = x
                var minY = y
                var maxY = y
                var containsTap = false

                while cursor < queue.count {
                    let index = queue[cursor]
                    cursor += 1
                    pixels.append(index)
                    let cx = index % width
                    let cy = index / width
                    minX = min(minX, cx)
                    maxX = max(maxX, cx)
                    minY = min(minY, cy)
                    maxY = max(maxY, cy)
                    if cx == tapX, cy == tapY {
                        containsTap = true
                    }

                    for dy in -1...1 {
                        for dx in -1...1 where dx != 0 || dy != 0 {
                            let nx = cx + dx
                            let ny = cy + dy
                            guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                            let next = ny * width + nx
                            guard mask[next], !visited[next] else { continue }
                            visited[next] = true
                            queue.append(next)
                        }
                    }
                }

                guard pixels.count >= minimumArea else { continue }
                let dx = max(minX - tapX, 0, tapX - maxX)
                let dy = max(minY - tapY, 0, tapY - maxY)
                guard pixels.count <= softMaximumArea || (allowLargeTapComponent && containsTap) else { continue }
                selections.append(
                    LowResMaskSelection(
                        minX: max(0, minX - 2),
                        minY: max(0, minY - 2),
                        maxX: min(width - 1, maxX + 2),
                        maxY: min(height - 1, maxY + 2),
                        pixels: pixels,
                        width: width,
                        height: height,
                        containsTap: containsTap,
                        distance: hypot(Double(dx), Double(dy))
                    )
                )
            }
        }

        return selections.sorted {
            if $0.containsTap != $1.containsTap { return $0.containsTap }
            if abs($0.distance - $1.distance) > 0.001 { return $0.distance < $1.distance }
            return $0.pixels.count > $1.pixels.count
        }.first
    }
}

private enum MultiArrayFloat {
    static func set(_ array: MLMultiArray, indexes: [Int], value: Float) {
        let offset = offset(in: array, indexes: indexes)
        switch array.dataType {
        case .float16:
            array.dataPointer.bindMemory(to: Float16.self, capacity: array.count)[offset] = Float16(value)
        case .float32:
            array.dataPointer.bindMemory(to: Float.self, capacity: array.count)[offset] = value
        case .double:
            array.dataPointer.bindMemory(to: Double.self, capacity: array.count)[offset] = Double(value)
        case .int32:
            array.dataPointer.bindMemory(to: Int32.self, capacity: array.count)[offset] = Int32(value)
        default:
            array[indexes.map(NSNumber.init(value:))] = NSNumber(value: value)
        }
    }

    static func value(_ array: MLMultiArray, indexes: [Int]) -> Float {
        let offset = offset(in: array, indexes: indexes)
        switch array.dataType {
        case .float16:
            return Float(array.dataPointer.bindMemory(to: Float16.self, capacity: array.count)[offset])
        case .float32:
            return array.dataPointer.bindMemory(to: Float.self, capacity: array.count)[offset]
        case .double:
            return Float(array.dataPointer.bindMemory(to: Double.self, capacity: array.count)[offset])
        case .int32:
            return Float(array.dataPointer.bindMemory(to: Int32.self, capacity: array.count)[offset])
        default:
            return array[indexes.map(NSNumber.init(value:))].floatValue
        }
    }

    private static func offset(in array: MLMultiArray, indexes: [Int]) -> Int {
        let strides = array.strides.map(\.intValue)
        return indexes.enumerated().reduce(0) { partial, item in
            let (index, value) = item
            guard strides.indices.contains(index) else { return partial }
            return partial + value * strides[index]
        }
    }
}
