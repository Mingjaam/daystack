import SwiftUI

enum DayStackTheme {
    static let ink = Color(red: 0.19, green: 0.16, blue: 0.19)
    static let muted = Color(red: 0.43, green: 0.36, blue: 0.40)
    static let paper = Color(red: 1.00, green: 0.98, blue: 0.95)
    static let blush = Color(red: 0.96, green: 0.75, blue: 0.82)
    static let blushDeep = Color(red: 0.82, green: 0.40, blue: 0.55)
    static let mint = Color(red: 0.76, green: 0.90, blue: 0.80)
    static let yellow = Color(red: 1.00, green: 0.89, blue: 0.58)
    static let blue = Color(red: 0.72, green: 0.84, blue: 1.00)

    static let navMaterial = Color(red: 1.0, green: 0.67, blue: 0.73).opacity(0.42)
    static let glassStroke = Color.white.opacity(0.62)
}

enum DayStackLayout {
    static func topChromePadding(safeAreaTop: CGFloat) -> CGFloat {
        max(80, safeAreaTop + 42)
    }

    static func modalTopChromePadding(height: CGFloat, safeAreaTop: CGFloat) -> CGFloat {
        max(height <= 700 ? 88 : 78, safeAreaTop + 24)
    }

    static func bottomChromePadding(safeAreaBottom: CGFloat) -> CGFloat {
        max(28, safeAreaBottom + 24)
    }

    static func contentBottomPadding(safeAreaBottom: CGFloat) -> CGFloat {
        104 + safeAreaBottom
    }
}

extension LinearGradient {
    static var dayStackBackground: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 1.00, green: 0.965, blue: 0.935),
                Color(red: 1.00, green: 0.985, blue: 0.955),
                Color(red: 0.965, green: 0.995, blue: 0.985)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
