import Foundation

/// How old a video in tvOS Home's Recommended for You may be.
public enum RecommendedAge: String, CaseIterable, Codable, Sendable {
    case anyTime
    case sevenDays
    case thirtyDays
    case threeMonths
    case oneYear

    public var title: String {
        switch self {
        case .anyTime: return String(localized: "Any Time")
        case .sevenDays: return String(localized: "7 Days")
        case .thirtyDays: return String(localized: "30 Days")
        case .threeMonths: return String(localized: "3 Months")
        case .oneYear: return String(localized: "1 Year")
        }
    }

    private var maxDays: Double? {
        switch self {
        case .anyTime: return nil
        case .sevenDays: return 7
        case .thirtyDays: return 30
        case .threeMonths: return 90
        case .oneYear: return 365
        }
    }

    /// Live videos carry no date but are always recent; other undated ones only pass `anyTime`.
    public func includes(_ video: Video) -> Bool {
        guard let maxDays, !video.isLive else { return true }
        guard let publishedAt = video.publishedAt else { return false }
        return -publishedAt.timeIntervalSinceNow < maxDays * 86_400
    }
}
