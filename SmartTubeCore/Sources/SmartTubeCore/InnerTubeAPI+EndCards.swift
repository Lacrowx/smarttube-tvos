import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - End cards

extension InnerTubeAPI {
    /// The video's end screen, read from its watch page: the player clients the app plays with
    /// leave it out, and the WEB player request no longer returns it. Empty when the video has none.
    public func fetchEndCards(videoId: String) async throws -> [EndCard] {
        let page = try await loadWatchPage(videoId: videoId)
        let cards = parseEndCards(fromWatchPage: page)
        tubeLog.notice("fetchEndCards id=\(videoId, privacy: .public) → \(cards.count, privacy: .public) cards")
        return cards
    }

    nonisolated func parseEndCards(fromWatchPage page: String) -> [EndCard] {
        guard let endscreen = WatchPageJSON.object(after: #""endscreen":"#, in: page) else { return [] }
        return parseEndCards(from: ["endscreen": endscreen])
    }

    /// `json` is a player response: its `endscreen.endscreenRenderer.elements`.
    nonisolated func parseEndCards(from json: [String: Any]) -> [EndCard] {
        guard let endscreen = (json["endscreen"] as? [String: Any])?["endscreenRenderer"] as? [String: Any],
            let elements = endscreen["elements"] as? [[String: Any]]
        else {
            tubeLog.notice("parseEndCards: no endscreen key in response (normal for iOS client)")
            return []
        }

        return elements.compactMap { element -> EndCard? in
            guard let renderer = element["endscreenElementRenderer"] as? [String: Any] else { return nil }

            let styleRaw = renderer["style"] as? String ?? ""
            let style = EndCard.Style(rawValue: styleRaw) ?? .unknown

            let endpoint = renderer["endpoint"] as? [String: Any]
            let watchEndpoint = endpoint?["watchEndpoint"] as? [String: Any]
            let videoId = watchEndpoint?["videoId"] as? String
            let playlistId = watchEndpoint?["playlistId"] as? String

            let title = (renderer["title"] as? [String: Any]).flatMap { extractText($0) } ?? ""
            let metadata = (renderer["metadata"] as? [String: Any]).flatMap { extractText($0) }

            let thumbnailURL = ((renderer["image"] as? [String: Any])?["thumbnails"] as? [[String: Any]])?
                .last.flatMap { $0["url"] as? String }.flatMap { URL(string: $0) }

            // NSNumber bridges all JSON numbers (int or float). Use .intValue so both
            // integer JSON numbers (e.g. 257357) and float ones (257357.0) are handled.
            // Some API versions return startMs/endMs as quoted strings; fall back to that.
            func parseInt(_ key: String) -> Int {
                if let n = renderer[key] as? NSNumber { return n.intValue }
                if let s = renderer[key] as? String { return Int(s) ?? 0 }
                return 0
            }

            // Position fields are always floats from the API (0–100 range).
            func parseDouble(_ key: String, default def: Double) -> Double {
                if let n = renderer[key] as? NSNumber { return n.doubleValue }
                return def
            }

            let left = parseDouble("left", default: 0)
            let top = parseDouble("top", default: 0)
            let width = parseDouble("width", default: 20)
            let aspectRatio = parseDouble("aspectRatio", default: 1.7778)
            let startMs = parseInt("startMs")
            let endMs = parseInt("endMs")
            let id = renderer["id"] as? String ?? UUID().uuidString

            tubeLog.notice(
                "endCard id=\(id, privacy: .public) style=\(styleRaw, privacy: .public) videoId=\(videoId ?? "nil", privacy: .public) startMs=\(startMs, privacy: .public) endMs=\(endMs, privacy: .public)"
            )

            return EndCard(
                id: id,
                style: style,
                videoId: videoId,
                title: title,
                thumbnailURL: thumbnailURL,
                left: left,
                top: top,
                width: width,
                aspectRatio: aspectRatio,
                startMs: startMs,
                endMs: endMs,
                playlistId: playlistId,
                metadata: metadata
            )
        }
    }
}

// MARK: - WatchPageJSON

/// Reads one JSON value out of a watch page, whose player response is a script's object literal.
enum WatchPageJSON {
    /// The object right after the first `key` (e.g. `"endscreen":`) in `page`; nil when the key
    /// is missing, isn't followed by an object, or the object doesn't parse.
    static func object(after key: String, in page: String) -> [String: Any]? {
        guard let keyEnd = page.range(of: key)?.upperBound else { return nil }
        let utf8 = page.utf8
        guard keyEnd < utf8.endIndex, utf8[keyEnd] == UInt8(ascii: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var index = keyEnd
        while index < utf8.endIndex {
            let byte = utf8[index]
            if inString {
                if escaped {
                    escaped = false
                } else if byte == UInt8(ascii: "\\") {
                    escaped = true
                } else if byte == UInt8(ascii: "\"") {
                    inString = false
                }
            } else if byte == UInt8(ascii: "\"") {
                inString = true
            } else if byte == UInt8(ascii: "{") {
                depth += 1
            } else if byte == UInt8(ascii: "}") {
                depth -= 1
                if depth == 0 {
                    let data = Data(utf8[keyEnd...index])
                    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                }
            }
            index = utf8.index(after: index)
        }
        return nil
    }
}
