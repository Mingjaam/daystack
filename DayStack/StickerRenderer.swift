import CoreGraphics
import UIKit

enum StickerRenderer {
    struct AlphaMaskComponent {
        let bounds: CGRect
        let mask: CGImage
        let pixelCount: Int
    }

    static func renderSticker(source: UIImage, cropRect: CGRect, mask: CGImage, label: String? = nil) -> UIImage? {
        guard let sourceImage = source.cgImage else { return nil }

        let sourceSize = CGSize(width: sourceImage.width, height: sourceImage.height)
        let crop = cropRect.integral.intersection(CGRect(origin: .zero, size: sourceSize))
        guard crop.width > 8, crop.height > 8 else { return nil }
        guard let croppedSource = sourceImage.cropping(to: crop) else { return nil }
        let appliedMask = verticallyFlippedMask(mask) ?? mask

        let contentFormat = UIGraphicsImageRendererFormat()
        contentFormat.scale = 1
        contentFormat.opaque = false

        let content = UIGraphicsImageRenderer(size: crop.size, format: contentFormat).image { rendererContext in
            let context = rendererContext.cgContext
            context.saveGState()
            context.clip(to: CGRect(origin: .zero, size: crop.size), mask: appliedMask)
            UIImage(cgImage: croppedSource, scale: 1, orientation: .up)
                .draw(in: CGRect(origin: .zero, size: crop.size))
            context.restoreGState()
        }

        let padding = max(13, min(28, max(crop.width, crop.height) * 0.06))
        let outputSize = CGSize(width: crop.width + padding * 2, height: crop.height + padding * 2)
        return UIGraphicsImageRenderer(size: outputSize, format: contentFormat).image { rendererContext in
            let context = rendererContext.cgContext
            let baseRect = CGRect(origin: CGPoint(x: padding, y: padding), size: crop.size)

            let outlineRadius = padding * 0.72
            // Tight, near-symmetric soft shadow hugging the cut-out edge — reads as a
            // soft shadow rather than a hard border.
            context.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: UIColor.black.withAlphaComponent(0.30).cgColor)
            drawOutline(context: context, mask: appliedMask, rect: baseRect, radius: outlineRadius)
            // Larger directional drop shadow for a lifted, sticker-on-paper feel.
            context.setShadow(offset: CGSize(width: 0, height: 10), blur: 20, color: UIColor.black.withAlphaComponent(0.16).cgColor)
            drawOutline(context: context, mask: appliedMask, rect: baseRect, radius: outlineRadius)
            context.setShadow(offset: .zero, blur: 0, color: nil)
            content.draw(in: baseRect)
        }
    }

    static func maskImage(width: Int, height: Int, alphaProvider: (Int, Int) -> UInt8) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                bytes[y * width + x] = alphaProvider(x, y)
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    static func ovalMask(size: CGSize) -> CGImage? {
        let width = max(1, Int(size.width.rounded()))
        let height = max(1, Int(size.height.rounded()))
        return maskImage(width: width, height: height) { x, y in
            let nx = (CGFloat(x) / CGFloat(max(width - 1, 1))) * 2 - 1
            let ny = (CGFloat(y) / CGFloat(max(height - 1, 1))) * 2 - 1
            return nx * nx + ny * ny <= 1 ? 255 : 0
        }
    }

    static func alphaBoundingBox(mask: CGImage) -> CGRect? {
        let width = mask.width
        let height = mask.height
        guard width > 0, height > 0 else { return nil }

        var bytes = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }
        context.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))

        var minX = width
        var minY = height
        var maxX = 0
        var maxY = 0
        var count = 0

        for y in 0..<height {
            for x in 0..<width where bytes[y * width + x] > 24 {
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
                count += 1
            }
        }

        guard count > 96, minX <= maxX, minY <= maxY else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1).insetBy(dx: -8, dy: -8)
    }

    static func alphaComponents(mask: CGImage, threshold: UInt8 = 24, minimumArea: Int = 96) -> [AlphaMaskComponent] {
        let width = mask.width
        let height = mask.height
        guard width > 0, height > 0 else { return [] }

        var bytes = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return []
        }
        context.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))

        var visited = [Bool](repeating: false, count: width * height)
        var components: [AlphaMaskComponent] = []

        for y in 0..<height {
            for x in 0..<width {
                let start = y * width + x
                guard bytes[start] > threshold, !visited[start] else { continue }

                var queue = [(x, y)]
                var cursor = 0
                visited[start] = true
                var pixels: [(Int, Int)] = []
                var minX = x
                var minY = y
                var maxX = x
                var maxY = y

                while cursor < queue.count {
                    let (cx, cy) = queue[cursor]
                    cursor += 1
                    pixels.append((cx, cy))
                    minX = min(minX, cx)
                    minY = min(minY, cy)
                    maxX = max(maxX, cx)
                    maxY = max(maxY, cy)

                    for dy in -1...1 {
                        for dx in -1...1 where dx != 0 || dy != 0 {
                            let nx = cx + dx
                            let ny = cy + dy
                            guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                            let next = ny * width + nx
                            guard bytes[next] > threshold, !visited[next] else { continue }
                            visited[next] = true
                            queue.append((nx, ny))
                        }
                    }
                }

                guard pixels.count >= minimumArea else { continue }

                let padding = 8
                let paddedMinX = max(0, minX - padding)
                let paddedMinY = max(0, minY - padding)
                let paddedMaxX = min(width - 1, maxX + padding)
                let paddedMaxY = min(height - 1, maxY + padding)
                let localWidth = paddedMaxX - paddedMinX + 1
                let localHeight = paddedMaxY - paddedMinY + 1
                var local = [UInt8](repeating: 0, count: localWidth * localHeight)

                for (px, py) in pixels {
                    let localIndex = (py - paddedMinY) * localWidth + (px - paddedMinX)
                    local[localIndex] = bytes[py * width + px]
                }

                guard let componentMask = maskImage(width: localWidth, height: localHeight, alphaProvider: { x, y in
                    local[y * localWidth + x]
                }) else {
                    continue
                }

                components.append(
                    AlphaMaskComponent(
                        bounds: CGRect(x: paddedMinX, y: paddedMinY, width: localWidth, height: localHeight),
                        mask: componentMask,
                        pixelCount: pixels.count
                    )
                )
            }
        }

        return components.sorted { $0.pixelCount > $1.pixelCount }
    }

    private static func drawOutline(context: CGContext, mask: CGImage, rect: CGRect, radius: CGFloat) {
        context.setFillColor(UIColor.white.cgColor)
        let steps = 28
        for index in 0..<steps {
            let angle = CGFloat(index) / CGFloat(steps) * .pi * 2
            let offset = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
            context.saveGState()
            context.clip(to: rect.offsetBy(dx: offset.x, dy: offset.y), mask: mask)
            context.fill(rect.offsetBy(dx: offset.x, dy: offset.y))
            context.restoreGState()
        }
    }

    private static func verticallyFlippedMask(_ mask: CGImage) -> CGImage? {
        let width = mask.width
        let height = mask.height
        guard width > 0, height > 0 else { return nil }

        var source = [UInt8](repeating: 0, count: width * height)
        guard let readContext = CGContext(
            data: &source,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }
        readContext.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))

        var flipped = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            let sourceStart = y * width
            let targetStart = (height - 1 - y) * width
            flipped[targetStart..<(targetStart + width)] = source[sourceStart..<(sourceStart + width)]
        }

        guard let provider = CGDataProvider(data: Data(flipped) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}
