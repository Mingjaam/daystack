import CoreGraphics
import CoreML
import UIKit

final class YOLOSegmentationStickerExtractor {
    private let modelLock = NSLock()
    private var cachedModel: MLModel?

    private let inputSize = 640
    private let prototypeSize = 160
    private let maskCoefficientCount = 32
    private let classCount = 80
    private let minimumConfidence: Float = 0.42
    private let maximumDetections = 8

    private let labels = [
        "person", "bicycle", "car", "motorcycle", "airplane", "bus", "train", "truck", "boat", "traffic light",
        "fire hydrant", "stop sign", "parking meter", "bench", "bird", "cat", "dog", "horse", "sheep", "cow",
        "elephant", "bear", "zebra", "giraffe", "backpack", "umbrella", "handbag", "tie", "suitcase", "frisbee",
        "skis", "snowboard", "sports ball", "kite", "baseball bat", "baseball glove", "skateboard", "surfboard", "tennis racket", "bottle",
        "wine glass", "cup", "fork", "knife", "spoon", "bowl", "banana", "apple", "sandwich", "orange",
        "broccoli", "carrot", "hot dog", "pizza", "donut", "cake", "chair", "couch", "potted plant", "bed",
        "dining table", "toilet", "tv", "laptop", "mouse", "remote", "keyboard", "cell phone", "microwave", "oven",
        "toaster", "sink", "refrigerator", "book", "clock", "vase", "scissors", "teddy bear", "hair drier", "toothbrush"
    ]

    private let ignoredLabels: Set<String> = [
        "person", "bicycle", "car", "motorcycle", "airplane", "bus", "train", "truck", "boat",
        "traffic light", "fire hydrant", "stop sign", "parking meter", "bench", "chair", "couch",
        "bed", "dining table", "toilet", "sink", "refrigerator", "spoon", "fork", "knife",
        "mouse", "remote", "keyboard"
    ]

    func extract(from image: UIImage) async throws -> [StickerCandidate] {
        try await Task.detached(priority: .userInitiated) {
            try self.extractSynchronously(from: image)
        }.value
    }

    private func extractSynchronously(from image: UIImage) throws -> [StickerCandidate] {
        let model = try loadModel()
        guard let pixelBuffer = image.dayStackPixelBuffer(width: inputSize, height: inputSize) else {
            throw StickerExtractionError.noImage
        }

        let input = try MLDictionaryFeatureProvider(dictionary: [
            "image": MLFeatureValue(pixelBuffer: pixelBuffer)
        ])
        let output = try model.prediction(from: input)
        guard
            let detectionsArray = output.featureValue(for: "var_1325")?.multiArrayValue,
            let prototypesArray = output.featureValue(for: "var_1363")?.multiArrayValue
        else {
            throw StickerExtractionError.analysisFailed
        }

        let detections = parseDetections(from: detectionsArray)
        let selected = nonMaxSuppression(detections)
        guard !selected.isEmpty else { return [] }

        let prototypeReader = MultiArrayReader(prototypesArray)
        return selected.compactMap { detection in
            makeCandidate(from: detection, image: image, prototypes: prototypeReader)
        }
    }

    private func loadModel() throws -> MLModel {
        modelLock.lock()
        defer { modelLock.unlock() }
        if let cachedModel {
            return cachedModel
        }
        guard let modelURL = Bundle.main.url(forResource: "YOLO11nSeg", withExtension: "mlmodelc") else {
            throw StickerExtractionError.noModel
        }
        let model = try MLModel(contentsOf: modelURL)
        cachedModel = model
        return model
    }

    private func parseDetections(from array: MLMultiArray) -> [YOLODetection] {
        let reader = MultiArrayReader(array)
        let shape = array.shape.map(\.intValue)
        let candidateCount = shape.last ?? 0
        guard candidateCount > 0 else { return [] }

        var detections: [YOLODetection] = []
        detections.reserveCapacity(64)
        let imageArea = CGFloat(inputSize * inputSize)

        for index in 0..<candidateCount {
            var bestClass = 0
            var bestScore: Float = 0
            for classIndex in 0..<classCount {
                let score = reader.value(channel: 4 + classIndex, index: index)
                if score > bestScore {
                    bestScore = score
                    bestClass = classIndex
                }
            }

            guard bestScore >= minimumConfidence else { continue }
            let label = labels.indices.contains(bestClass) ? labels[bestClass] : "object"
            guard !ignoredLabels.contains(label) else { continue }

            let centerX = CGFloat(reader.value(channel: 0, index: index))
            let centerY = CGFloat(reader.value(channel: 1, index: index))
            let width = CGFloat(reader.value(channel: 2, index: index))
            let height = CGFloat(reader.value(channel: 3, index: index))
            let rect = CGRect(
                x: centerX - width / 2,
                y: centerY - height / 2,
                width: width,
                height: height
            ).intersection(CGRect(x: 0, y: 0, width: inputSize, height: inputSize))

            guard rect.width >= 28, rect.height >= 28 else { continue }
            let areaRatio = (rect.width * rect.height) / imageArea
            guard areaRatio >= 0.004 else { continue }
            guard areaRatio < 0.55 else { continue }
            let aspectRatio = max(rect.width, rect.height) / max(1, min(rect.width, rect.height))
            guard aspectRatio <= 6.0 else { continue }

            var coefficients = [Float](repeating: 0, count: maskCoefficientCount)
            for coefficientIndex in 0..<maskCoefficientCount {
                coefficients[coefficientIndex] = reader.value(channel: 4 + classCount + coefficientIndex, index: index)
            }

            detections.append(
                YOLODetection(
                    label: label,
                    confidence: bestScore,
                    inputRect: rect,
                    coefficients: coefficients
                )
            )
        }

        return detections.sorted { $0.confidence > $1.confidence }
    }

    private func nonMaxSuppression(_ detections: [YOLODetection]) -> [YOLODetection] {
        var selected: [YOLODetection] = []
        for detection in detections {
            guard selected.count < maximumDetections else { break }
            let isDuplicate = selected.contains { existing in
                detection.inputRect.iou(with: existing.inputRect) > 0.48
            }
            if !isDuplicate {
                selected.append(detection)
            }
        }
        return selected
    }

    private func makeCandidate(
        from detection: YOLODetection,
        image: UIImage,
        prototypes: MultiArrayReader
    ) -> StickerCandidate? {
        let localWidth = max(1, Int(detection.inputRect.width.rounded(.up)))
        let localHeight = max(1, Int(detection.inputRect.height.rounded(.up)))
        let pixelSize = image.dayStackPixelSize
        let crop = CGRect(
            x: detection.inputRect.minX / CGFloat(inputSize) * pixelSize.width,
            y: detection.inputRect.minY / CGFloat(inputSize) * pixelSize.height,
            width: detection.inputRect.width / CGFloat(inputSize) * pixelSize.width,
            height: detection.inputRect.height / CGFloat(inputSize) * pixelSize.height
        )
        var localMask = [Bool](repeating: false, count: localWidth * localHeight)

        for y in 0..<localHeight {
            for x in 0..<localWidth {
                let inputX = min(max(detection.inputRect.minX + CGFloat(x), 0), CGFloat(inputSize - 1))
                let inputY = min(max(detection.inputRect.minY + CGFloat(y), 0), CGFloat(inputSize - 1))
                let protoX = min(max(Int(inputX / CGFloat(inputSize) * CGFloat(prototypeSize)), 0), prototypeSize - 1)
                let protoY = min(max(Int(inputY / CGFloat(inputSize) * CGFloat(prototypeSize)), 0), prototypeSize - 1)

                var sum: Float = 0
                for coefficientIndex in 0..<maskCoefficientCount {
                    sum += detection.coefficients[coefficientIndex] * prototypes.value(maskChannel: coefficientIndex, x: protoX, y: protoY)
                }
                guard sigmoid(sum) > 0.50 else { continue }

                localMask[y * localWidth + x] = true
            }
        }

        localMask = fillSmallHoles(
            localMask,
            width: localWidth,
            height: localHeight,
            maximumHoleArea: max(48, Int(Double(localWidth * localHeight) * 0.010))
        )

        guard localMask.contains(true) else { return nil }
        guard let mask = StickerRenderer.maskImage(width: localWidth, height: localHeight, alphaProvider: { x, y in
            localMask[y * localWidth + x] ? 255 : 0
        }) else {
            return nil
        }

        guard let sticker = StickerRenderer.renderSticker(source: image, cropRect: crop, mask: mask, label: detection.label) else {
            return nil
        }

        return StickerCandidate(
            label: detection.label,
            confidence: Double(detection.confidence),
            image: sticker,
            sourceBounds: crop
        )
    }

    private func sigmoid(_ value: Float) -> Float {
        1 / (1 + exp(-value))
    }

    private func fillSmallHoles(_ mask: [Bool], width: Int, height: Int, maximumHoleArea: Int) -> [Bool] {
        var outside = [Bool](repeating: false, count: width * height)
        var queue: [(Int, Int)] = []

        func enqueueIfBackground(_ x: Int, _ y: Int) {
            guard x >= 0, x < width, y >= 0, y < height else { return }
            let index = y * width + x
            guard !mask[index], !outside[index] else { return }
            outside[index] = true
            queue.append((x, y))
        }

        for x in 0..<width {
            enqueueIfBackground(x, 0)
            enqueueIfBackground(x, height - 1)
        }
        for y in 0..<height {
            enqueueIfBackground(0, y)
            enqueueIfBackground(width - 1, y)
        }

        var cursor = 0
        while cursor < queue.count {
            let (x, y) = queue[cursor]
            cursor += 1
            enqueueIfBackground(x + 1, y)
            enqueueIfBackground(x - 1, y)
            enqueueIfBackground(x, y + 1)
            enqueueIfBackground(x, y - 1)
        }

        var filled = mask
        var visited = outside
        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                guard !mask[index], !visited[index] else { continue }

                var holeQueue = [(x, y)]
                var holePixels: [Int] = []
                visited[index] = true
                var holeCursor = 0

                while holeCursor < holeQueue.count {
                    let (cx, cy) = holeQueue[holeCursor]
                    holeCursor += 1
                    holePixels.append(cy * width + cx)

                    for (nx, ny) in [(cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)] where nx >= 0 && nx < width && ny >= 0 && ny < height {
                        let next = ny * width + nx
                        guard !mask[next], !visited[next] else { continue }
                        visited[next] = true
                        holeQueue.append((nx, ny))
                    }
                }

                guard holePixels.count <= maximumHoleArea else { continue }
                for holeIndex in holePixels {
                    filled[holeIndex] = true
                }
            }
        }
        return filled
    }
}

private struct YOLODetection {
    let label: String
    let confidence: Float
    let inputRect: CGRect
    let coefficients: [Float]
}

private final class YOLOImageColorSampler {
    private let width: Int
    private let height: Int
    private let bytes: [UInt8]
    private let background: YOLORGB
    private let backgroundHSV: YOLOHSV

    init?(image: UIImage) {
        guard let cgImage = image.cgImage else { return nil }
        width = cgImage.width
        height = cgImage.height

        var data = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &data,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        bytes = data

        background = Self.estimatedBorderColor(width: width, height: height, bytes: data)
        backgroundHSV = background.hsv
    }

    func isForegroundLike(x: CGFloat, y: CGFloat) -> Bool {
        let sampleX = min(max(Int(x.rounded()), 0), width - 1)
        let sampleY = min(max(Int(y.rounded()), 0), height - 1)
        let color = colorAt(x: sampleX, y: sampleY)
        let hsv = color.hsv
        let rawHueDistance = abs(hsv.hue - backgroundHSV.hue)
        let hueDistance = min(rawHueDistance, 1 - rawHueDistance) * 360

        let dr = Double(color.r) - Double(background.r)
        let dg = Double(color.g) - Double(background.g)
        let db = Double(color.b) - Double(background.b)
        let saturationBoost = abs(max(Double(color.r), Double(color.g), Double(color.b)) - min(Double(color.r), Double(color.g), Double(color.b))) * 0.18
        let distance = sqrt(dr * dr + dg * dg + db * db) + saturationBoost

        return distance > 30
            && (
                hsv.saturation > backgroundHSV.saturation + 0.07
                || (hueDistance > 14 && hsv.saturation > 0.10)
                || hsv.value < backgroundHSV.value - 0.30
            )
    }

    private func colorAt(x: Int, y: Int) -> YOLORGB {
        let offset = (y * width + x) * 4
        return YOLORGB(r: bytes[offset], g: bytes[offset + 1], b: bytes[offset + 2])
    }

    private static func estimatedBorderColor(width: Int, height: Int, bytes: [UInt8]) -> YOLORGB {
        let margin = max(4, min(width, height) / 30)
        var red = 0.0
        var green = 0.0
        var blue = 0.0
        var count = 0.0

        for y in 0..<height {
            for x in 0..<width where x < margin || x >= width - margin || y < margin || y >= height - margin {
                let offset = (y * width + x) * 4
                red += Double(bytes[offset])
                green += Double(bytes[offset + 1])
                blue += Double(bytes[offset + 2])
                count += 1
            }
        }

        guard count > 0 else { return YOLORGB(r: 245, g: 238, b: 225) }
        return YOLORGB(r: UInt8(red / count), g: UInt8(green / count), b: UInt8(blue / count))
    }
}

private struct YOLORGB {
    let r: UInt8
    let g: UInt8
    let b: UInt8

    var hsv: YOLOHSV {
        let red = Double(r) / 255
        let green = Double(g) / 255
        let blue = Double(b) / 255
        let maxValue = max(red, green, blue)
        let minValue = min(red, green, blue)
        let delta = maxValue - minValue

        let rawHue: Double
        if delta == 0 {
            rawHue = 0
        } else if maxValue == red {
            rawHue = ((green - blue) / delta).truncatingRemainder(dividingBy: 6) / 6
        } else if maxValue == green {
            rawHue = (((blue - red) / delta) + 2) / 6
        } else {
            rawHue = (((red - green) / delta) + 4) / 6
        }

        return YOLOHSV(
            hue: rawHue < 0 ? rawHue + 1 : rawHue,
            saturation: maxValue == 0 ? 0 : delta / maxValue,
            value: maxValue
        )
    }
}

private struct YOLOHSV {
    let hue: Double
    let saturation: Double
    let value: Double
}

private struct MultiArrayReader {
    private let array: MLMultiArray
    private let strides: [Int]
    private let floatPointer: UnsafeMutablePointer<Float>?
    private let float16Pointer: UnsafeMutablePointer<UInt16>?
    private let doublePointer: UnsafeMutablePointer<Double>?

    init(_ array: MLMultiArray) {
        self.array = array
        strides = array.strides.map(\.intValue)
        switch array.dataType {
        case .float32:
            floatPointer = array.dataPointer.bindMemory(to: Float.self, capacity: array.count)
            float16Pointer = nil
            doublePointer = nil
        case .float16:
            floatPointer = nil
            float16Pointer = array.dataPointer.bindMemory(to: UInt16.self, capacity: array.count)
            doublePointer = nil
        case .double:
            floatPointer = nil
            float16Pointer = nil
            doublePointer = array.dataPointer.bindMemory(to: Double.self, capacity: array.count)
        default:
            floatPointer = nil
            float16Pointer = nil
            doublePointer = nil
        }
    }

    func value(channel: Int, index: Int) -> Float {
        let offset: Int
        if strides.count >= 3 {
            offset = channel * strides[1] + index * strides[2]
        } else {
            offset = channel * 8400 + index
        }
        return value(at: offset)
    }

    func value(maskChannel: Int, x: Int, y: Int) -> Float {
        let offset: Int
        if strides.count >= 4 {
            offset = maskChannel * strides[1] + y * strides[2] + x * strides[3]
        } else {
            offset = (maskChannel * 160 * 160) + y * 160 + x
        }
        return value(at: offset)
    }

    private func value(at offset: Int) -> Float {
        if let floatPointer {
            return floatPointer[offset]
        }
        if let float16Pointer {
            return Float(Float16(bitPattern: float16Pointer[offset]))
        }
        if let doublePointer {
            return Float(doublePointer[offset])
        }
        return array[[NSNumber(value: offset)]].floatValue
    }
}

extension CGRect {
    func iou(with other: CGRect) -> CGFloat {
        let intersection = intersection(other)
        guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else { return 0 }
        let intersectionArea = intersection.width * intersection.height
        let unionArea = width * height + other.width * other.height - intersectionArea
        guard unionArea > 0 else { return 0 }
        return intersectionArea / unionArea
    }
}
