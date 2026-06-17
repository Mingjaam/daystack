import CoreVideo
import UIKit

extension UIImage {
    var dayStackPixelSize: CGSize {
        CGSize(width: size.width * scale, height: size.height * scale)
    }

    func dayStackNormalized(maxLength: CGFloat = 1600) -> UIImage {
        let sourceSize = dayStackPixelSize
        guard sourceSize.width > 0, sourceSize.height > 0 else { return self }

        let ratio = min(1, maxLength / max(sourceSize.width, sourceSize.height))
        if ratio >= 1, imageOrientation == .up, scale == 1 {
            return self
        }

        let targetSize = CGSize(
            width: max(1, (sourceSize.width * ratio).rounded()),
            height: max(1, (sourceSize.height * ratio).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    func dayStackStickerStorageImage(maxPixelLength: CGFloat = 640) -> UIImage {
        let sourceSize = dayStackPixelSize
        guard sourceSize.width > 0, sourceSize.height > 0 else { return self }

        let ratio = min(1, maxPixelLength / max(sourceSize.width, sourceSize.height))
        guard ratio < 1 else { return self }

        let targetSize = CGSize(
            width: max(1, (sourceSize.width * ratio).rounded()),
            height: max(1, (sourceSize.height * ratio).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    func dayStackPixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let options: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32ARGB,
            options as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer = buffer else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(pixelBuffer),
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
            )
        else {
            return nil
        }

        context.interpolationQuality = .high
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        if let cgImage {
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        } else {
            UIGraphicsPushContext(context)
            draw(in: CGRect(x: 0, y: 0, width: width, height: height))
            UIGraphicsPopContext()
        }
        return pixelBuffer
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
