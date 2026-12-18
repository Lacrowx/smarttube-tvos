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
        let elapsed = max(now.timeIntervalSince(publishedAt), minute)
        func count(_ unit: TimeInterval) -> Int { -Int(elapsed / unit) }
        switch elapsed {
        case ..<hour: return DateComponents(minute: count(minute))
        case ..<day: return DateComponents(hour: count(hour))
        case ..<(7 * day): return DateComponents(day: count(day))
        case ..<(30 * day): return DateComponents(weekOfMonth: count(7 * day))
        // 360–364 days are 12 thirty-day months, but not yet a year.
        case ..<(365 * day): return DateComponents(month: max(count(30 * day), -11))
        default: return DateComponents(year: count(365 * day))
        }
    }

    /// `nil` for a date in the future (a premiere or stream that hasn't started).
    public static func label(
        publishedAt: Date, now: Date = Date(), locale: Locale = .autoupdatingCurrent
    ) -> String? {
        // A few minutes ahead is an approximate date or a clock that is off: just now.
        guard publishedAt.timeIntervalSince(now) < 10 * minute else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .numeric
        return formatter.localizedString(from: components(publishedAt: publishedAt, now: now))
    }
}

extension Video {
    /// The age in the app's language where YouTube gave one; its own text is always English.
    public var localizedAge: String? {
        guard let publishedTimeText, !publishedTimeText.isEmpty else { return nil }
        return publishedAt.flatMap { VideoAge.label(publishedAt: $0) } ?? publishedTimeText
    }
}
