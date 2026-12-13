import Foundation

extension InnerTubeAPI {
    /// The first `thumbnailBadgeViewModel.text` under a lockup's thumbnail overlays that parses
    /// as a duration ("12:34", "1:02:03").
    func lockupBadgeDuration(in obj: Any, depth: Int = 0) -> TimeInterval? {
        guard depth < 8 else { return nil }
        if let dict = obj as? [String: Any] {
            if let badge = dict["thumbnailBadgeViewModel"] as? [String: Any],
                let text = badge["text"] as? String,
                let duration = parseDuration(text.trimmingCharacters(in: .whitespaces))
            {
                return duration
            }
            for value in dict.values {
                if let duration = lockupBadgeDuration(in: value, depth: depth + 1) { return duration }
            }
        } else if let array = obj as? [Any] {
            for item in array {
                if let duration = lockupBadgeDuration(in: item, depth: depth + 1) { return duration }
            }
        }
        return nil
    }
}
