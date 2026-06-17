import Foundation
import UIKit

struct CodablePoint: Codable, Hashable {
    var x: Double
    var y: Double

    static let centerTop = CodablePoint(x: 0.5, y: 0.78)
}

struct StickerRecord: Identifiable, Codable, Equatable {
    var id: UUID
    var dayKey: String
    var label: String
    var fileName: String
    var createdAt: Date
    var normalizedPosition: CodablePoint
    var rotation: Double
    var scale: Double
}

struct StickerCandidate: Identifiable {
    var id = UUID()
    var label: String
    var confidence: Double
    var image: UIImage
    var sourceBounds: CGRect?
}

struct DaySummary: Identifiable {
    var id: String { dayKey }
    var dayKey: String
    var date: Date
    var count: Int
}

extension Date {
    var dayStackKey: String {
        DayStackFormatters.dayKey.string(from: self)
    }
}

enum DayStackFormatters {
    static let dayKey: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static let displayDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "M월 d일 EEEE"
        return formatter
    }()

    static let monthTitle: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "yyyy년 M월"
        return formatter
    }()
}
