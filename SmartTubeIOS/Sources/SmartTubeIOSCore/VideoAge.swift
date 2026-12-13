import Foundation

// MARK: - VideoAge

/// How long ago a video was published, as the player shows it under the title: "5 hours ago",
/// "3 days ago", "2 weeks ago", "6 months ago", "2 years ago".
public enum VideoAge {
    private static let minute: TimeInterval = 60
    private static let hour: TimeInterval = 3_600
    private static let day: TimeInterval = 86_400

    /// The steps YouTube uses (days up to a week, weeks up to a month, months up to a year), with
    /// the unit lengths `InnerTubeAPI.parseRelativeDate` gives its texts, so a date parsed from
    /// "2 years ago" reads "2 years ago" again.
    static func components(publishedAt: Date, now: Date) -> DateComponents {
        // A date in the future (an approximate date, a clock that is off) reads as just now.
        let elapsed = max(now.timeIntervalSince(publishedAt), minute)
        func count(_ unit: TimeInterval) -> Int { -Int(elapsed / unit) }
        switch elapsed {
        case ..<hour: return DateComponents(minute: count(minute))
        case ..<day: return DateComponents(hour: count(hour))
        case ..<(7 * day): return DateComponents(day: count(day))
        case ..<(30 * day): return DateComponents(weekOfMonth: count(7 * day))
        case ..<(365 * day): return DateComponents(month: count(30 * day))
        default: return DateComponents(year: count(365 * day))
        }
    }

    public static func label(
        publishedAt: Date, now: Date = Date(), locale: Locale = .autoupdatingCurrent
    ) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .numeric
        return formatter.localizedString(from: components(publishedAt: publishedAt, now: now))
    }
}
