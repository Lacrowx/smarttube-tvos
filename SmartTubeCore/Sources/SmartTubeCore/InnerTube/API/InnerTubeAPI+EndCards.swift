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
        let elements = JSONNode(json)["endscreen", "endscreenRenderer", "elements"].list
        return elements.compactMap { element in
            let card = element["endscreenElementRenderer"]
            guard card.object != nil else { return nil }
            let watchEndpoint = card["endpoint", "watchEndpoint"]
            /// Some answers have the times as strings.
            func milliseconds(_ key: String) -> Int {
                card[key].number?.intValue ?? card[key].string.flatMap { Int($0) } ?? 0
            }
            /// In percent of the video's frame.
            func position(_ key: String, default value: Double) -> Double {
                card[key].number?.doubleValue ?? value
            }
            return EndCard(
                id: card["id"].string ?? UUID().uuidString,
                style: card["style"].string.flatMap(EndCard.Style.init) ?? .unknown,
                videoId: watchEndpoint["videoId"].string,
                title: card["title"].text ?? "",
                thumbnailURL: card["image", "thumbnails"].lastImageURL,
                left: position("left", default: 0),
                top: position("top", default: 0),
                width: position("width", default: 20),
                aspectRatio: position("aspectRatio", default: 1.7778),
                startMs: milliseconds("startMs"),
                endMs: milliseconds("endMs"),
                playlistId: watchEndpoint["playlistId"].string,
                metadata: card["metadata"].text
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
