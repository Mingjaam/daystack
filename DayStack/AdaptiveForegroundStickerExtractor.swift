import UIKit

final class AdaptiveForegroundStickerExtractor {
    func extract(from image: UIImage) async throws -> [StickerCandidate] {
        await Task.detached(priority: .userInitiated) {
            self.extractSynchronously(from: image)
        }.value
    }

    private func extractSynchronously(from image: UIImage) -> [StickerCandidate] {
        let small = image.dayStackNormalized(maxLength: 520)
        guard let sample = PixelSample(image: small) else { return [] }
        let background = sample.estimatedBorderColor()
        let distances = sample.colorDistances(from: background)
        let baseThreshold = max(38, sample.borderDistanceStandardDeviation(distances: distances) * 2.45)
        let thresholds = [1.0, 1.25, 1.5, 1.75, 2.1, 2.5, 3.0].map { baseThreshold * $0 }
        let minimumArea = max(320, Int(Double(sample.width * sample.height) * 0.003))
        let maximumArea = Int(Double(sample.width * sample.height) * 0.34)

        var candidatesByThreshold: [[MaskComponent]] = []

        for threshold in thresholds {
            var mask = sample.foregroundMask(background: background, distances: distances, threshold: threshold)
            mask = Morphology.erode(mask, width: sample.width, height: sample.height, radius: 1)
            mask = Morphology.dilate(mask, width: sample.width, height: sample.height, radius: 1)

            let components = ConnectedComponentFinder.components(
                mask: mask,
                width: sample.width,
                height: sample.height,
                minimumArea: minimumArea,
                maximumArea: maximumArea
            )
            let filtered = components.filter { component in
                Self.isQualityComponent(component, sample: sample)
            }
            candidatesByThreshold.append(filtered)
        }

        let selectedComponents = Self.selectStableComponents(candidatesByThreshold)

        return selectedComponents.prefix(8).compactMap { component in
            let padded = component.padded(by: 10, width: sample.width, height: sample.height)
            var localMask = padded.localMask(from: component)
            localMask = sample.refinedLocalMask(
                localMask,
                in: padded,
                globalBackground: background
            )
            localMask = Morphology.fillSmallHoles(
                localMask,
                width: padded.width,
                height: padded.height,
                maximumHoleArea: max(36, Int(Double(padded.width * padded.height) * 0.012))
            )

            guard let maskImage = StickerRenderer.maskImage(width: padded.width, height: padded.height, alphaProvider: { x, y in
                localMask[y * padded.width + x] ? 255 : 0
            }) else {
                return nil
            }

            let pixelSize = image.dayStackPixelSize
            let scaleX = pixelSize.width / CGFloat(sample.width)
            let scaleY = pixelSize.height / CGFloat(sample.height)
            let crop = CGRect(
                x: CGFloat(padded.minX) * scaleX,
                y: CGFloat(padded.minY) * scaleY,
                width: CGFloat(padded.width) * scaleX,
                height: CGFloat(padded.height) * scaleY
            )

            guard let sticker = StickerRenderer.renderSticker(source: image, cropRect: crop, mask: maskImage) else {
                return nil
            }
            return StickerCandidate(
                label: "AI sticker",
                confidence: min(0.92, Double(component.area) / 18_000),
                image: sticker,
                sourceBounds: crop
            )
        }
    }

    private static func isQualityComponent(_ component: MaskComponent, sample: PixelSample) -> Bool {
        let aspectRatio = Double(max(component.width, component.height)) / Double(max(1, min(component.width, component.height)))
        guard aspectRatio <= 5.5 else { return false }

        let borderPixels = sample.borderPixelCount(for: component)
        let borderRatio = Double(borderPixels) / Double(component.area)
        guard borderRatio < 0.28 else { return false }

        return true
    }

    private static func selectStableComponents(_ candidates: [[MaskComponent]]) -> [MaskComponent] {
        guard !candidates.isEmpty else { return [] }

        var best: [MaskComponent] = []
        var bestScore = -1.0

        for (index, components) in candidates.enumerated() {
            let count = components.count
            let totalArea = components.reduce(0) { $0 + $1.area }
            let prevCount = index > 0 ? candidates[index - 1].count : count
            let nextCount = index < candidates.count - 1 ? candidates[index + 1].count : count
            let stability = (count == prevCount ? 1 : 0) + (count == nextCount ? 1 : 0)

            let countScore = min(Double(count), 4.0)
            let areaScore = min(Double(totalArea) / 8000.0, 3.0)
            let score = countScore + areaScore + Double(stability) * 0.8

            if score > bestScore {
                bestScore = score
                best = components
            }
        }

        return best
    }
}

private struct PixelSample {
    let width: Int
    let height: Int
    let bytes: [UInt8]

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
    }

    func estimatedBorderColor() -> RGB {
        let margin = max(4, min(width, height) / 30)
        var r = 0.0
        var g = 0.0
        var b = 0.0
        var count = 0.0

        for y in 0..<height {
            for x in 0..<width where x < margin || x >= width - margin || y < margin || y >= height - margin {
                let color = colorAt(x: x, y: y)
                r += Double(color.r)
                g += Double(color.g)
                b += Double(color.b)
                count += 1
            }
        }
        guard count > 0 else { return RGB(r: 245, g: 238, b: 225) }
        return RGB(r: UInt8(r / count), g: UInt8(g / count), b: UInt8(b / count))
    }

    func colorDistances(from background: RGB) -> [Double] {
        var values = [Double](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let color = colorAt(x: x, y: y)
                let dr = Double(color.r) - Double(background.r)
                let dg = Double(color.g) - Double(background.g)
                let db = Double(color.b) - Double(background.b)
                let saturationBoost = abs(max(Double(color.r), Double(color.g), Double(color.b)) - min(Double(color.r), Double(color.g), Double(color.b))) * 0.18
                values[y * width + x] = sqrt(dr * dr + dg * dg + db * db) + saturationBoost
            }
        }
        return values
    }

    func borderDistanceStandardDeviation(distances: [Double]) -> Double {
        let margin = max(4, min(width, height) / 30)
        var border: [Double] = []
        border.reserveCapacity(width * 2 + height * 2)
        for y in 0..<height {
            for x in 0..<width where x < margin || x >= width - margin || y < margin || y >= height - margin {
                border.append(distances[y * width + x])
            }
        }
        guard !border.isEmpty else { return 14 }
        let mean = border.reduce(0, +) / Double(border.count)
        let variance = border.reduce(0) { $0 + pow($1 - mean, 2) } / Double(border.count)
        return sqrt(variance)
    }

    func foregroundMask(background: RGB, distances: [Double], threshold: Double) -> [Bool] {
        let backgroundHSV = background.hsv
        var mask = [Bool](repeating: false, count: width * height)

        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                guard distances[index] > threshold else { continue }

                let color = colorAt(x: x, y: y)
                let hsv = color.hsv
                let rawHueDistance = abs(hsv.hue - backgroundHSV.hue)
                let hueDistance = min(rawHueDistance, 1 - rawHueDistance) * 360

                let objectLike = hsv.saturation > backgroundHSV.saturation + 0.10
                    || (hueDistance > 18 && hsv.saturation > 0.11)
                    || hsv.value < backgroundHSV.value - 0.46
                let shadowLike = hueDistance < 18
                    && hsv.saturation < backgroundHSV.saturation + 0.13
                    && hsv.value < backgroundHSV.value - 0.08
                    && hsv.value > backgroundHSV.value - 0.44

                mask[index] = objectLike && !shadowLike
            }
        }

        return mask
    }

    func refinedLocalMask(_ mask: [Bool], in padded: MaskComponent, globalBackground: RGB) -> [Bool] {
        guard mask.count == padded.width * padded.height else { return mask }

        let localBackground = estimatedLocalBackground(in: padded, excluding: mask) ?? globalBackground
        var removable = [Bool](repeating: false, count: mask.count)
        var queue: [(Int, Int)] = []
        var queued = [Bool](repeating: false, count: mask.count)

        func isOutsideAdjacent(_ x: Int, _ y: Int) -> Bool {
            for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] {
                guard nx >= 0, nx < padded.width, ny >= 0, ny < padded.height else { return true }
                if !mask[ny * padded.width + nx] {
                    return true
                }
            }
            return false
        }

        for y in 0..<padded.height {
            for x in 0..<padded.width where mask[y * padded.width + x] {
                let globalX = padded.minX + x
                let globalY = padded.minY + y
                let color = colorAt(x: globalX, y: globalY)
                let index = y * padded.width + x
                removable[index] = color.isPaperLike(localBackground: localBackground, globalBackground: globalBackground)
                if removable[index], isOutsideAdjacent(x, y) {
                    queued[index] = true
                    queue.append((x, y))
                }
            }
        }

        var output = mask
        var cursor = 0
        var removedCount = 0
        while cursor < queue.count {
            let (x, y) = queue[cursor]
            cursor += 1
            let index = y * padded.width + x
            guard output[index], removable[index] else { continue }
            output[index] = false
            removedCount += 1

            for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where nx >= 0 && nx < padded.width && ny >= 0 && ny < padded.height {
                let next = ny * padded.width + nx
                guard output[next], removable[next], !queued[next] else { continue }
                queued[next] = true
                queue.append((nx, ny))
            }
        }

        let originalCount = mask.reduce(0) { $0 + ($1 ? 1 : 0) }
        let remainingCount = output.reduce(0) { $0 + ($1 ? 1 : 0) }
        guard removedCount > 0, remainingCount >= max(80, Int(Double(originalCount) * 0.32)) else {
            return mask
        }

        return Morphology.removeSmallComponents(
            output,
            width: padded.width,
            height: padded.height,
            minimumArea: max(10, Int(Double(originalCount) * 0.006))
        )
    }

    private func estimatedLocalBackground(in padded: MaskComponent, excluding mask: [Bool]) -> RGB? {
        var r = 0.0
        var g = 0.0
        var b = 0.0
        var count = 0.0
        let edgeBand = max(1, min(4, min(padded.width, padded.height) / 8))

        for y in 0..<padded.height {
            for x in 0..<padded.width {
                let index = y * padded.width + x
                let isEdge = x < edgeBand || y < edgeBand || x >= padded.width - edgeBand || y >= padded.height - edgeBand
                guard isEdge || !mask[index] else { continue }
                let color = colorAt(x: padded.minX + x, y: padded.minY + y)
                r += Double(color.r)
                g += Double(color.g)
                b += Double(color.b)
                count += 1
            }
        }

        guard count > 0 else { return nil }
        return RGB(r: UInt8(r / count), g: UInt8(g / count), b: UInt8(b / count))
    }

    private func colorAt(x: Int, y: Int) -> RGB {
        let offset = (y * width + x) * 4
        return RGB(r: bytes[offset], g: bytes[offset + 1], b: bytes[offset + 2])
    }

    func borderPixelCount(for component: MaskComponent) -> Int {
        var count = 0
        for (x, y) in component.pixels {
            if x <= 1 || y <= 1 || x >= width - 2 || y >= height - 2 {
                count += 1
            }
        }
        return count
    }
}

private struct RGB {
    let r: UInt8
    let g: UInt8
    let b: UInt8

    var hsv: HSV {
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

        return HSV(
            hue: rawHue < 0 ? rawHue + 1 : rawHue,
            saturation: maxValue == 0 ? 0 : delta / maxValue,
            value: maxValue
        )
    }

    func distance(to other: RGB) -> Double {
        let dr = Double(r) - Double(other.r)
        let dg = Double(g) - Double(other.g)
        let db = Double(b) - Double(other.b)
        return sqrt(dr * dr + dg * dg + db * db)
    }

    func isPaperLike(localBackground: RGB, globalBackground: RGB) -> Bool {
        let colorHSV = hsv
        let localHSV = localBackground.hsv
        let globalHSV = globalBackground.hsv
        let localHueDistance = hueDistance(to: localHSV)
        let globalHueDistance = hueDistance(to: globalHSV)
        let localDistance = distance(to: localBackground)
        let globalDistance = distance(to: globalBackground)

        let veryClosePaper = localDistance < 26 || globalDistance < 28
        let localShadow = localHueDistance < 14
            && colorHSV.saturation < localHSV.saturation + 0.08
            && colorHSV.value < localHSV.value - 0.045
            && colorHSV.value > localHSV.value - 0.34
        let weakPaper = globalHueDistance < 18
            && colorHSV.saturation < max(0.20, globalHSV.saturation + 0.10)
            && localDistance < 52
            && colorHSV.value > 0.46

        return veryClosePaper || localShadow || weakPaper
    }

    private func hueDistance(to other: HSV) -> Double {
        let raw = abs(hsv.hue - other.hue)
        return min(raw, 1 - raw) * 360
    }
}

private struct HSV {
    let hue: Double
    let saturation: Double
    let value: Double
}

private struct MaskComponent {
    let minX: Int
    let minY: Int
    let maxX: Int
    let maxY: Int
    let pixels: [(Int, Int)]

    var width: Int { maxX - minX + 1 }
    var height: Int { maxY - minY + 1 }
    var area: Int { pixels.count }

    func padded(by padding: Int, width imageWidth: Int, height imageHeight: Int) -> MaskComponent {
        MaskComponent(
            minX: max(0, minX - padding),
            minY: max(0, minY - padding),
            maxX: min(imageWidth - 1, maxX + padding),
            maxY: min(imageHeight - 1, maxY + padding),
            pixels: pixels
        )
    }

    func localMask(from component: MaskComponent) -> [Bool] {
        var local = [Bool](repeating: false, count: width * height)
        for (x, y) in component.pixels {
            let lx = x - minX
            let ly = y - minY
            guard lx >= 0, lx < width, ly >= 0, ly < height else { continue }
            local[ly * width + lx] = true
        }
        return local
    }
}

private enum ConnectedComponentFinder {
    static func components(mask: [Bool], width: Int, height: Int, minimumArea: Int, maximumArea: Int) -> [MaskComponent] {
        var visited = [Bool](repeating: false, count: width * height)
        var components: [MaskComponent] = []

        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                guard mask[index], !visited[index] else { continue }

                var queue = [(x, y)]
                var cursor = 0
                visited[index] = true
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
                        let next = ny * width + nx
                        guard mask[next], !visited[next] else { continue }
                        visited[next] = true
                        queue.append((nx, ny))
                    }
                }

                guard pixels.count >= minimumArea, pixels.count <= maximumArea else { continue }
                components.append(MaskComponent(minX: minX, minY: minY, maxX: maxX, maxY: maxY, pixels: pixels))
            }
        }

        return components.sorted { $0.area > $1.area }
    }
}

private enum Morphology {
    static func dilate(_ mask: [Bool], width: Int, height: Int, radius: Int) -> [Bool] {
        guard radius > 0 else { return mask }
        var output = mask
        for y in 0..<height {
            for x in 0..<width where mask[y * width + x] {
                for dy in -radius...radius {
                    for dx in -radius...radius {
                        let nx = x + dx
                        let ny = y + dy
                        guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                        output[ny * width + nx] = true
                    }
                }
            }
        }
        return output
    }

    static func erode(_ mask: [Bool], width: Int, height: Int, radius: Int) -> [Bool] {
        guard radius > 0 else { return mask }
        var output = mask
        for y in 0..<height {
            for x in 0..<width {
                var keep = true
                for dy in -radius...radius where keep {
                    for dx in -radius...radius {
                        let nx = x + dx
                        let ny = y + dy
                        if nx < 0 || nx >= width || ny < 0 || ny >= height || !mask[ny * width + nx] {
                            keep = false
                            break
                        }
                    }
                }
                output[y * width + x] = keep
            }
        }
        return output
    }

    static func fillHoles(_ mask: [Bool], width: Int, height: Int) -> [Bool] {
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
        for index in filled.indices where !mask[index] && !outside[index] {
            filled[index] = true
        }
        return filled
    }

    static func fillSmallHoles(_ mask: [Bool], width: Int, height: Int, maximumHoleArea: Int) -> [Bool] {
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

    static func removeSmallComponents(_ mask: [Bool], width: Int, height: Int, minimumArea: Int) -> [Bool] {
        var visited = [Bool](repeating: false, count: width * height)
        var output = [Bool](repeating: false, count: width * height)

        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                guard mask[index], !visited[index] else { continue }

                var queue = [(x, y)]
                var pixels: [Int] = []
                var cursor = 0
                visited[index] = true

                while cursor < queue.count {
                    let (cx, cy) = queue[cursor]
                    cursor += 1
                    pixels.append(cy * width + cx)

                    for (nx, ny) in [(cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)] where nx >= 0 && nx < width && ny >= 0 && ny < height {
                        let next = ny * width + nx
                        guard mask[next], !visited[next] else { continue }
                        visited[next] = true
                        queue.append((nx, ny))
                    }
                }

                guard pixels.count >= minimumArea else { continue }
                for pixel in pixels {
                    output[pixel] = true
                }
            }
        }

        return output.contains(true) ? output : mask
    }
}
