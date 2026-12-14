import Foundation
import OSLog

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Text extraction helpers

extension InnerTubeAPI {

    nonisolated func extractText(_ dict: [String: Any]) -> String? {
        if let simple = dict["simpleText"] as? String { return simple }
        if let runs = dict["runs"] as? [[String: Any]] {
            return runs.compactMap { $0["text"] as? String }.joined()
        }
        return nil
    }

    /// For collab videos YouTube renders the author line as multiple runs, e.g.
    /// [{"text":"Inequality Media", browseId:"UC_IM"}, {"text":" and "},
    ///  {"text":"Robert Reich", browseId:"UC_RBR"}].
    /// extractText() joins them all → "Inequality Media and Robert Reich".
    /// This helper returns only the run whose browseEndpoint.browseId matches
    /// `channelId`, falling back to the full extractText result when no run matches.
    nonisolated func extractText(_ dict: [String: Any], matchingChannelId channelId: String) -> String? {
        guard let runs = dict["runs"] as? [[String: Any]] else {
            return extractText(dict)
        }
        for run in runs {
            guard let text = run["text"] as? String, !text.trimmingCharacters(in: .whitespaces).isEmpty else {
                continue
            }
            let browseId =
                ((run["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any])?["browseId"]
                as? String
            if browseId == channelId { return text }
        }
        return extractText(dict)
    }

    nonisolated func parseDuration(_ text: String) -> TimeInterval? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        switch parts.count {
        case 2: return TimeInterval(parts[0] * 60 + parts[1])
        case 3: return TimeInterval(parts[0] * 3600 + parts[1] * 60 + parts[2])
        default: return nil
        }
    }

    /// Extracts the display title from an itemSectionRenderer header dict.
    nonisolated func extractSectionTitle(from header: [String: Any]) -> String? {
        let rendererKeys = [
            "tileGroupHeaderRenderer",
            "itemSectionHeaderRenderer",
            "richSectionHeaderRenderer",
            "sectionHeaderRenderer",
        ]
        for key in rendererKeys {
            if let renderer = header[key] as? [String: Any],
                let titleObj = renderer["title"] as? [String: Any],
                let text = extractText(titleObj)
            {
                return text
            }
        }
        return nil
    }

    /// Maps a section label ("Today", "Yesterday", …) to an approximate Date.
    nonisolated func parseSectionDate(_ title: String) -> Date? {
        let cal = Calendar.current
        let now = Date.now
        let startOfToday = cal.startOfDay(for: now)
        let fmt: (Date?) -> String = { d in d?.ISO8601Format() ?? "nil" }
        switch title.lowercased() {
        case "today":
            let d = startOfToday
            tubeLog.debug("parseSectionDate '\(title, privacy: .public)' → today (\(fmt(d), privacy: .public))")
            return d
        case "yesterday":
            let d = cal.date(byAdding: .day, value: -1, to: startOfToday)
            tubeLog.debug("parseSectionDate '\(title, privacy: .public)' → -1d (\(fmt(d), privacy: .public))")
            return d
        case "this week":
            let d = cal.date(byAdding: .day, value: -4, to: startOfToday)
            tubeLog.debug("parseSectionDate '\(title, privacy: .public)' → -4d (\(fmt(d), privacy: .public))")
            return d
        case "last week":
            let d = cal.date(byAdding: .day, value: -10, to: startOfToday)
            tubeLog.debug("parseSectionDate '\(title, privacy: .public)' → -10d (\(fmt(d), privacy: .public))")
            return d
        case "earlier this month":
            let d = cal.date(byAdding: .day, value: -15, to: startOfToday)
            tubeLog.debug("parseSectionDate '\(title, privacy: .public)' → -15d (\(fmt(d), privacy: .public))")
            return d
        case "this month":
            let d = cal.date(byAdding: .day, value: -7, to: startOfToday)
            tubeLog.debug("parseSectionDate '\(title, privacy: .public)' → -7d (\(fmt(d), privacy: .public))")
            return d
        case "last month":
            let d = cal.date(byAdding: .month, value: -1, to: startOfToday)
            tubeLog.debug("parseSectionDate '\(title, privacy: .public)' → -1mo (\(fmt(d), privacy: .public))")
            return d
        default:
            let d = parseRelativeDate(title)
            tubeLog.debug(
                "parseSectionDate '\(title, privacy: .public)' → relativeDate fallback → \(fmt(d), privacy: .public)")
            return d
        }
    }

    /// Parses "Scheduled for 5/27/26, 4:00 PM" style strings from upcoming video tiles.
    /// Returns the scheduled future date, or nil if the format is not recognised.
    nonisolated func parseScheduledDate(_ text: String) -> Date? {
        let prefix = "Scheduled for"
        guard text.hasPrefix(prefix) else { return nil }  // no "Scheduled for" prefix → bail early
        let stripped = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        if let date = TextFormats.scheduledDate.date(from: stripped) {
            tubeLog.debug("parseScheduledDate '\(text, privacy: .public)' → \(date.ISO8601Format(), privacy: .public)")
            return date
        }
        tubeLog.debug("parseScheduledDate '\(text, privacy: .public)' → no match")
        return nil
    }

    /// "11mo ago" → "11 months ago": related videos abbreviate their dates. Other text stays
    /// as it is.
    nonisolated func spellingOutRelativeDate(_ text: String) -> String {
        let units = [
            "s": "second", "sec": "second", "m": "minute", "min": "minute", "h": "hour", "hr": "hour", "d": "day",
            "w": "week", "wk": "week", "mo": "month", "y": "year", "yr": "year",
        ]
        guard let match = text.firstMatch(of: /(\d+)\s*([a-z]+?)s?\s+ago/), let unit = units[String(match.2)]
        else { return text }
        return text.replacingCharacters(in: match.range, with: "\(match.1) \(unit)\(match.1 == "1" ? "" : "s") ago")
    }

    nonisolated func parseRelativeDate(_ text: String) -> Date? {
        let stripped =
            spellingOutRelativeDate(text)
            .replacingOccurrences(of: #"^(Streamed|Premiered|Started)\s+"#, with: "", options: .regularExpression)
            .lowercased()
        guard
            let match = TextFormats.relativeDate.firstMatch(
                in: stripped, range: NSRange(stripped.startIndex..., in: stripped)),
            let valueRange = Range(match.range(at: 1), in: stripped),
            let unitRange = Range(match.range(at: 2), in: stripped),
            let value = Int(stripped[valueRange])
        else {
            tubeLog.debug("parseRelativeDate '\(text, privacy: .public)' → no regex match")
            return nil
        }
        let unit = String(stripped[unitRange])
        let seconds: TimeInterval
        switch unit {
        case "second": seconds = TimeInterval(value)
        case "minute": seconds = TimeInterval(value * 60)
        case "hour": seconds = TimeInterval(value * 3_600)
        case "day": seconds = TimeInterval(value * 86_400)
        case "week": seconds = TimeInterval(value * 7 * 86_400)
        case "month": seconds = TimeInterval(value * 30 * 86_400)
        case "year": seconds = TimeInterval(value * 365 * 86_400)
        default: return nil
        }
        let result = Date(timeIntervalSinceNow: -seconds)
        tubeLog.debug(
            "parseRelativeDate '\(text, privacy: .public)' → \(value, privacy: .public) \(unit, privacy: .public)(s) ago → \(result.ISO8601Format(), privacy: .public)"
        )
        return result
    }

    /// A view count from a metadata line that may also be the age or something else:
    /// "1.2K views" and "829 watching" count, "3 days ago" does not. A compact count
    /// ("1.2K") counts on its own; a plain number only next to "view" or "watching".
    nonisolated func extractViewCount(_ text: String) -> Int? {
        let lower = text.lowercased()
        if lower.contains("view") || lower.contains("watching") { return extractNumber(text) }
        return extractCompactNumber(text)
    }

    /// Whether `lowerText` names bots as a word ("bot", "bots"), not inside "both" or "robot".
    static func mentionsBot(_ lowerText: String) -> Bool {
        lowerText.range(of: #"\bbots?\b"#, options: .regularExpression) != nil
    }

    nonisolated func extractNumber(_ text: String) -> Int? {
        if let compact = extractCompactNumber(text) { return compact }
        // Plain path: strip non-digits (handles commas in "1,234 views")
        let digits = text.replacingOccurrences(of: ",", with: "")
            .components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
        return digits.isEmpty ? nil : Int(digits)
    }

    nonisolated private func extractCompactNumber(_ text: String) -> Int? {
        // Suffix path: extract leading decimal + K/M/B multiplier (e.g. "1.5K" → 1500)
        if let match = TextFormats.compactNumber.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
            let numRange = Range(match.range(at: 1), in: text),
            let suffixRange = Range(match.range(at: 2), in: text)
        {
            let numStr = text[numRange].replacingOccurrences(of: ",", with: "")
            if let value = Double(numStr) {
                let suffix = text[suffixRange].uppercased()
                let multiplier: Double
                switch suffix {
                case "K": multiplier = 1_000
                case "M": multiplier = 1_000_000
                case "B": multiplier = 1_000_000_000
                default: multiplier = 1
                }
                return Int(value * multiplier)
            }
        }
        return nil
    }
}

/// Formatters and patterns the text parsers use for every item, built once.
enum TextFormats {
    /// "5/27/26, 4:00 PM" of "Scheduled for 5/27/26, 4:00 PM".
    static let scheduledDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "M/d/yy, h:mm a"
        return formatter
    }()

    /// "Dec 11, 2026" (UTC).
    static let publishDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "MMM d, yyyy"
        return formatter
    }()

    /// "3 days ago": the number and the unit.
    static let relativeDate = pattern(#"(\d+)\s+(second|minute|hour|day|week|month|year)s?\s+ago"#)
    /// "1.5K": the number and the K/M/B suffix.
    static let compactNumber = pattern(#"([\d,]+(?:\.\d+)?)\s*([KkMmBb])\b"#)
    /// "12,345" or "1.2K": the number and an optional K/M/B suffix.
    static let likeCount = pattern(#"(\d[\d,.  ]*)\s?([KkMmBb]\b)?"#)

    /// The patterns above are literals; a typo is caught by the tests that use them.
    private static func pattern(_ pattern: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern)
        } catch {
            preconditionFailure("invalid pattern \(pattern): \(error)")
        }
    }
}
