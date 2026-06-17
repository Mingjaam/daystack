import UIKit

enum DemoStickerFactory {
    static func makeDemoCandidates() -> [StickerCandidate] {
        [
            StickerCandidate(label: "커피 컵", confidence: 1, image: makeCoffeeCup()),
            StickerCandidate(label: "노트", confidence: 1, image: makeNotebook()),
            StickerCandidate(label: "튤립", confidence: 1, image: makeTulip()),
            StickerCandidate(label: "스낵", confidence: 1, image: makeCookies())
        ]
    }

    static func makeFallbackSticker(from image: UIImage) -> StickerCandidate {
        let normalized = image.dayStackNormalized(maxLength: 900)
        let size = normalized.size
        let cropSide = min(size.width, size.height) * 0.72
        let crop = CGRect(
            x: (size.width - cropSide) / 2,
            y: (size.height - cropSide) / 2,
            width: cropSide,
            height: cropSide
        )
        let sticker: UIImage
        if let mask = StickerRenderer.ovalMask(size: crop.size),
           let rendered = StickerRenderer.renderSticker(source: normalized, cropRect: crop, mask: mask) {
            sticker = rendered
        } else {
            sticker = normalized
        }
        return StickerCandidate(label: "오늘의 조각", confidence: 0.5, image: sticker)
    }

    static func makeSamplePhoto(assetName: String = "AISamplePhoto") -> UIImage {
        if let asset = UIImage(named: assetName) {
            return asset
        }
        if let asset = UIImage(named: "AISamplePhoto") {
            return asset
        }

        let size = CGSize(width: 1200, height: 900)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            UIColor(red: 0.83, green: 0.78, blue: 0.70, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.18).cgColor)
            cg.setLineWidth(2)
            for y in stride(from: 40, through: Int(size.height), by: 38) {
                cg.move(to: CGPoint(x: 0, y: CGFloat(y)))
                cg.addCurve(
                    to: CGPoint(x: size.width, y: CGFloat(y + (y % 4) * 2)),
                    control1: CGPoint(x: size.width * 0.33, y: CGFloat(y - 16)),
                    control2: CGPoint(x: size.width * 0.66, y: CGFloat(y + 18))
                )
                cg.strokePath()
            }

            let stickers = makeDemoCandidates().map(\.image)
            let placements = [
                CGRect(x: 130, y: 120, width: 250, height: 300),
                CGRect(x: 480, y: 95, width: 260, height: 320),
                CGRect(x: 785, y: 135, width: 260, height: 330),
                CGRect(x: 410, y: 500, width: 340, height: 260)
            ]
            for (image, rect) in zip(stickers, placements) {
                image.draw(in: rect)
            }
        }
    }

    private static func makeCoffeeCup() -> UIImage {
        drawSticker(size: CGSize(width: 220, height: 270)) { cg in
            let cup = UIBezierPath(roundedRect: CGRect(x: 68, y: 82, width: 86, height: 132), cornerRadius: 14)
            let sleeve = UIBezierPath(roundedRect: CGRect(x: 58, y: 116, width: 106, height: 70), cornerRadius: 13)
            let lid = UIBezierPath(roundedRect: CGRect(x: 52, y: 58, width: 120, height: 34), cornerRadius: 13)
            strokeWhiteAndFill(cg, path: cup, fill: UIColor(red: 0.80, green: 0.63, blue: 0.43, alpha: 1))
            strokeWhiteAndFill(cg, path: sleeve, fill: UIColor(red: 0.66, green: 0.42, blue: 0.24, alpha: 1))
            strokeWhiteAndFill(cg, path: lid, fill: UIColor(red: 0.10, green: 0.10, blue: 0.10, alpha: 1))
            cg.setFillColor(UIColor.black.withAlphaComponent(0.16).cgColor)
            cg.fillEllipse(in: CGRect(x: 70, y: 64, width: 80, height: 12))
        }
    }

    private static func makeNotebook() -> UIImage {
        drawSticker(size: CGSize(width: 230, height: 260)) { cg in
            let cover = UIBezierPath(roundedRect: CGRect(x: 58, y: 46, width: 124, height: 170), cornerRadius: 13)
            strokeWhiteAndFill(cg, path: cover, fill: UIColor(red: 0.62, green: 0.70, blue: 0.59, alpha: 1))

            let label = UIBezierPath(roundedRect: CGRect(x: 92, y: 86, width: 62, height: 42), cornerRadius: 4)
            label.lineWidth = 7
            UIColor.white.withAlphaComponent(0.92).setFill()
            label.fill()

            cg.setStrokeColor(UIColor(red: 0.36, green: 0.41, blue: 0.34, alpha: 0.28).cgColor)
            cg.setLineWidth(3)
            for y in stride(from: 70, through: 196, by: 18) {
                cg.move(to: CGPoint(x: 64, y: CGFloat(y)))
                cg.addLine(to: CGPoint(x: 72, y: CGFloat(y)))
                cg.strokePath()
            }
        }
    }

    private static func makeTulip() -> UIImage {
        drawSticker(size: CGSize(width: 230, height: 280)) { cg in
            cg.setLineCap(.round)
            cg.setLineWidth(22)
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.move(to: CGPoint(x: 126, y: 214))
            cg.addLine(to: CGPoint(x: 116, y: 112))
            cg.strokePath()

            cg.setLineWidth(10)
            cg.setStrokeColor(UIColor(red: 0.31, green: 0.62, blue: 0.30, alpha: 1).cgColor)
            cg.move(to: CGPoint(x: 126, y: 214))
            cg.addLine(to: CGPoint(x: 116, y: 112))
            cg.strokePath()

            let leftLeaf = UIBezierPath()
            leftLeaf.move(to: CGPoint(x: 118, y: 178))
            leftLeaf.addCurve(to: CGPoint(x: 62, y: 146), controlPoint1: CGPoint(x: 96, y: 146), controlPoint2: CGPoint(x: 72, y: 139))
            leftLeaf.addCurve(to: CGPoint(x: 116, y: 196), controlPoint1: CGPoint(x: 76, y: 178), controlPoint2: CGPoint(x: 96, y: 194))
            let rightLeaf = UIBezierPath()
            rightLeaf.move(to: CGPoint(x: 124, y: 176))
            rightLeaf.addCurve(to: CGPoint(x: 178, y: 138), controlPoint1: CGPoint(x: 146, y: 144), controlPoint2: CGPoint(x: 169, y: 132))
            rightLeaf.addCurve(to: CGPoint(x: 132, y: 198), controlPoint1: CGPoint(x: 170, y: 172), controlPoint2: CGPoint(x: 154, y: 190))
            strokeWhiteAndFill(cg, path: leftLeaf, fill: UIColor(red: 0.34, green: 0.68, blue: 0.35, alpha: 1))
            strokeWhiteAndFill(cg, path: rightLeaf, fill: UIColor(red: 0.40, green: 0.72, blue: 0.37, alpha: 1))

            let petal = UIBezierPath()
            petal.move(to: CGPoint(x: 115, y: 54))
            petal.addCurve(to: CGPoint(x: 160, y: 86), controlPoint1: CGPoint(x: 151, y: 44), controlPoint2: CGPoint(x: 168, y: 68))
            petal.addCurve(to: CGPoint(x: 114, y: 134), controlPoint1: CGPoint(x: 154, y: 118), controlPoint2: CGPoint(x: 135, y: 135))
            petal.addCurve(to: CGPoint(x: 74, y: 90), controlPoint1: CGPoint(x: 86, y: 133), controlPoint2: CGPoint(x: 67, y: 113))
            petal.addCurve(to: CGPoint(x: 115, y: 54), controlPoint1: CGPoint(x: 80, y: 66), controlPoint2: CGPoint(x: 96, y: 57))
            strokeWhiteAndFill(cg, path: petal, fill: UIColor(red: 0.96, green: 0.42, blue: 0.44, alpha: 1))
        }
    }

    private static func makeCookies() -> UIImage {
        drawSticker(size: CGSize(width: 250, height: 210)) { cg in
            let colors = [
                UIColor(red: 0.85, green: 0.62, blue: 0.31, alpha: 1),
                UIColor(red: 0.91, green: 0.70, blue: 0.40, alpha: 1),
                UIColor(red: 0.80, green: 0.55, blue: 0.26, alpha: 1)
            ]
            let rects = [
                CGRect(x: 55, y: 80, width: 82, height: 62),
                CGRect(x: 102, y: 58, width: 84, height: 64),
                CGRect(x: 90, y: 110, width: 78, height: 58)
            ]
            for (index, rect) in rects.enumerated() {
                let cookie = UIBezierPath(ovalIn: rect)
                strokeWhiteAndFill(cg, path: cookie, fill: colors[index])
                cg.setFillColor(UIColor(red: 0.34, green: 0.16, blue: 0.09, alpha: 1).cgColor)
                for chip in 0..<5 {
                    let px = rect.minX + CGFloat((chip * 17 + index * 9) % 56) + 12
                    let py = rect.minY + CGFloat((chip * 13 + index * 7) % 34) + 12
                    cg.fillEllipse(in: CGRect(x: px, y: py, width: 8, height: 8))
                }
            }
        }
    }

    private static func drawSticker(size: CGSize, draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            cg.setShadow(offset: CGSize(width: 0, height: 8), blur: 16, color: UIColor.black.withAlphaComponent(0.16).cgColor)
            draw(cg)
        }
    }

    private static func strokeWhiteAndFill(_ cg: CGContext, path: UIBezierPath, fill: UIColor) {
        cg.saveGState()
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        path.lineWidth = 22
        UIColor.white.setStroke()
        path.stroke()
        fill.setFill()
        path.fill()
        cg.restoreGState()
    }
}
