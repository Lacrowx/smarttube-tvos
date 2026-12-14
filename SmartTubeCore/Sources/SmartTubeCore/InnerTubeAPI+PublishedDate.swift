import Foundation

// MARK: - Publish date from a `/next` response
//
// The WEB response's `videoPrimaryInfoRenderer` has `relativeDateText` ("2 days ago", "Streamed
// 5 hours ago") and `dateText` ("Dec 11, 2026", "Streamed live on Dec 11, 2026"). Requests ask
// for English (`hl=en`), so both parse as English. No fixture in this repo pins the shape; a
// response without them gives `nil` and the player shows no age.

extension InnerTubeAPI {

    /// When the video was published, or `nil` when the response doesn't say.
    nonisolated func parsePublishedDate(from json: [String: Any]) -> Date? {
        guard let info = Self.firstDictionary(named: "videoPrimaryInfoRenderer", in: json, depth: 0) else {
            return nil
        }
        if let relative = (info["relativeDateText"] as? [String: Any]).flatMap({ extractText($0) }),
            let date = parseRelativeDate(relative)
        {
            return date
        }
        return (info["dateText"] as? [String: Any]).flatMap { extractText($0) }.flatMap(Self.dateFromDateText)
    }

    /// "Dec 11, 2026", also after a prefix such as "Premiered" or "Streamed live on".
    static func dateFromDateText(_ text: String) -> Date? {
        let pattern = #"[A-Z][a-z]{2} \d{1,2}, \d{4}"#
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "MMM d, yyyy"
        return formatter.date(from: String(text[range]))
    }

    private static func firstDictionary(named key: String, in object: Any, depth: Int) -> [String: Any]? {
        guard depth < 30 else { return nil }
        if let dictionary = object as? [String: Any] {
            if let found = dictionary[key] as? [String: Any] { return found }
            for value in dictionary.values {
                if let found = firstDictionary(named: key, in: value, depth: depth + 1) { return found }
            }
        } else if let array = object as? [Any] {
            for item in array {
                if let found = firstDictionary(named: key, in: item, depth: depth + 1) { return found }
            }
        }
        return nil
    }
}
