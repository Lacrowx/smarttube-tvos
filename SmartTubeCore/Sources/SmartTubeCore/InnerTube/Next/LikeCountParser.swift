import Foundation
import os

private let likeCountLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Like count from a `/next` response
//
// No fixture in this repo pins the shape, so every layout YouTube is known to have used is tried,
// most exact first, and the log says which one answered (or which candidates were seen):
// 1. `likeCountEntity.likeCountIfIndifferentNumber` (WEB, entity mutations): "12345"
// 2. `likeButtonRenderer.likeCount` (TV): 12345
// 3. `likeCountEntity.expandedLikeCountIfIndifferent.content`: "12,345"
// 4. The like button's accessibility text (`segmentedLikeDislikeButtonViewModel` or the older
//    `segmentedLikeDislikeButtonRenderer`): "like this video along with 12,345 other people"
// 5. The like button's short title: "12K" (approximate)
// The WEB response used here is anonymous, so "if indifferent" is the video's whole count.

extension InnerTubeAPI {

    /// The video's like count, or `nil` when the response doesn't carry one (likes hidden, or a
    /// layout not known here).
    static func parseLikeCount(from json: [String: Any]) -> Int? {
        var candidates: [Int: (count: Int, source: String)] = [:]
        func offer(_ priority: Int, _ count: Int?, _ source: String) {
            guard let count, count >= 0, candidates[priority] == nil else { return }
            candidates[priority] = (count, source)
        }
        JSONNode(json).forEachObject { object in
            let entity = object["likeCountEntity"]
            offer(1, number(entity["likeCountIfIndifferentNumber"]), "likeCountEntity number")
            let expanded = entity["expandedLikeCountIfIndifferent", "content"].string
            offer(3, expanded.flatMap(countFromText), "likeCountEntity expanded")
            offer(2, number(object["likeButtonRenderer", "likeCount"]), "likeButtonRenderer.likeCount")
            let viewModel = object["segmentedLikeDislikeButtonViewModel", "likeButtonViewModel"]
            offer(4, firstString("accessibilityText", in: viewModel).flatMap(countFromText), "like a11y")
            offer(5, firstString("title", in: viewModel).flatMap(countFromText), "like title")
            let button = object["segmentedLikeDislikeButtonRenderer", "likeButton"]
            offer(4, firstString("label", in: button).flatMap(countFromText), "like label")
            offer(5, firstString("simpleText", in: button).flatMap(countFromText), "like text")
            return true
        }
        guard let best = candidates.keys.min().flatMap({ candidates[$0] }) else {
            likeCountLog.notice("parseLikeCount → none")
            return nil
        }
        let seen = candidates.keys.sorted().compactMap { candidates[$0] }.map { "\($0.source)=\($0.count)" }
        likeCountLog.notice(
            "parseLikeCount → \(best.count, privacy: .public) (\(seen.joined(separator: ", "), privacy: .public))")
        return best.count
    }

    /// A count given as a JSON number or a string of digits.
    private static func number(_ node: JSONNode) -> Int? {
        node.number?.intValue ?? node.string.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// The first `key` string anywhere under `node`.
    private static func firstString(_ key: String, in node: JSONNode) -> String? {
        node.find { $0[key].string ?? $0[key, "content"].string }
    }

    /// "12,345 likes" → 12345, "1.2K" → 1200, "3M" → 3000000; `nil` without a number.
    static func countFromText(_ text: String) -> Int? {
        guard let match = TextFormats.likeCount.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
            let numberRange = Range(match.range(at: 1), in: text)
        else { return nil }
        // A trailing separator ("12,345." at the end of a sentence) isn't part of the number.
        let raw = String(text[numberRange]).trimmingCharacters(in: CharacterSet(charactersIn: ",.\u{00A0}\u{202F}"))
        if let suffixRange = Range(match.range(at: 2), in: text) {
            let multiplier: Double
            switch text[suffixRange].uppercased() {
            case "K": multiplier = 1_000
            case "M": multiplier = 1_000_000
            default: multiplier = 1_000_000_000
            }
            guard let value = Double(raw.replacingOccurrences(of: ",", with: ".")) else { return nil }
            return Int((value * multiplier).rounded())
        }
        let digits = raw.filter(\.isASCII).filter(\.isNumber)
        return digits.isEmpty ? nil : Int(digits)
    }
}
