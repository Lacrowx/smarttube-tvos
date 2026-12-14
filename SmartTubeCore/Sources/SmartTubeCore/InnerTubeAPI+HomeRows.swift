import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Multi-shelf home row parser

extension InnerTubeAPI {

    /// Walks the JSON looking for `richShelfRenderer` sections (YouTube home feed).
    /// Each shelf becomes a VideoGroup with layout == .row; the feed's own grid items (signed-out
    /// Home lists them between the shelves) become the first row.
    /// If no shelves are found, falls back to the flat parser.
    nonisolated func parseVideoGroupRows(from json: [String: Any]) -> [VideoGroup] {
        var rows: [VideoGroup] = []
        var gridVideos: [Video] = []
        // The feed's continuation wins over one found inside a section (that pages the section).
        var (feedToken, sectionToken): (String?, String?) = (nil, nil)
        var sectionNesting = 0

        // Renderer keys that are known ad/promoted slots — skip silently.
        let adRendererKeys: Set<String> = [
            "adSlotRenderer", "adRenderer", "promotedSparklesVideoRenderer",
            "promotedVideoRenderer", "adBreakServiceRenderer",
            "movingThumbnailRenderer",
        ]

        func dumpJSON(_ obj: Any) -> String {
            guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
                let str = String(data: data, encoding: .utf8)
            else { return "<unserializable>" }
            // Truncate to avoid flooding the log
            return str.count > 2000 ? String(str.prefix(2000)) + "\n...(truncated)" : str
        }

        /// The video of a known item renderer (`.some(nil)` when it doesn't parse); `nil` for others.
        func shelfItem(_ dict: [String: Any]) -> Video?? {
            if let r = dict["videoRenderer"] as? [String: Any] { return .some(parseVideoRenderer(r)) }
            if let r = dict["reelItemRenderer"] as? [String: Any] { return .some(parseReelItemRenderer(r)) }
            if let r = dict["lockupViewModel"] as? [String: Any] { return .some(parseLockupViewModel(r)) }
            if let r = dict["shortsLockupViewModel"] as? [String: Any] {
                return .some(parseShortsLockupViewModel(r))
            }
            return nil
        }

        func walkShelfContents(_ obj: Any, depth: Int = 0) -> [Video] {
            guard depth < 50 else {
                tubeLog.warning("walkShelfContents: depth limit (50) reached — skipping subtree")
                return []
            }
            var videos: [Video] = []
            if let dict = obj as? [String: Any] {
                if let item = shelfItem(dict) {
                    if let item { videos.append(item) }
                } else if let ri = dict["richItemRenderer"] as? [String: Any],
                    let content = ri["content"] as? [String: Any]
                {
                    if let item = shelfItem(content) {
                        if let item { videos.append(item) }
                    } else if content["continuationItemRenderer"] != nil {
                        // A shelf's own "more" entry; the feed's token is read by `walk`.
                    } else {
                        let contentKeys = content.keys.sorted()
                        let isAd = contentKeys.contains(where: { adRendererKeys.contains($0) })
                        if isAd {
                            tubeLog.debug(
                                "walkShelfContents: skipping ad richItemRenderer keys=\(contentKeys, privacy: .public)")
                        } else {
                            tubeLog.notice(
                                "walkShelfContents: unrecognised richItemRenderer — add key to adRendererKeys if it is an ad\nkeys=\(contentKeys, privacy: .public)\nJSON=\(dumpJSON(content), privacy: .public)"
                            )
                            for value in content.values { videos += walkShelfContents(value, depth: depth + 1) }
                        }
                    }
                } else {
                    let dictKeys = dict.keys.sorted()
                    let isAd = dictKeys.contains(where: { adRendererKeys.contains($0) })
                    if isAd {
                        tubeLog.debug("walkShelfContents: skipping ad renderer keys=\(dictKeys, privacy: .public)")
                    } else {
                        for value in dict.values { videos += walkShelfContents(value, depth: depth + 1) }
                    }
                }
            } else if let arr = obj as? [Any] {
                for item in arr { videos += walkShelfContents(item, depth: depth + 1) }
            }
            return videos
        }

        func walk(_ obj: Any, depth: Int = 0) {
            guard depth < 50 else {
                tubeLog.warning("parseHomeSections: walk depth limit (50) reached — skipping subtree")
                return
            }
            if let dict = obj as? [String: Any] {
                if let shelf = dict["richShelfRenderer"] as? [String: Any] {
                    let title = (shelf["title"] as? [String: Any]).flatMap { extractText($0) }
                    let videos = walkShelfContents(shelf["contents"] as Any)
                    if !videos.isEmpty {
                        rows.append(VideoGroup(title: title, videos: videos, layout: .row))
                    }
                    return
                }
                if let shelf = dict["reelShelfRenderer"] as? [String: Any] {
                    let title = (shelf["title"] as? [String: Any]).flatMap { extractText($0) }
                    let videos = walkShelfContents(shelf["items"] as Any)
                    if !videos.isEmpty {
                        rows.append(VideoGroup(title: title, videos: videos, layout: .row))
                    }
                    return
                }
                if let token = Self.continuationItemToken(in: dict) {
                    if sectionNesting == 0 { feedToken = token } else { sectionToken = token }
                    return
                }
                // The feed's own grid items, outside any shelf.
                if let item = dict["richItemRenderer"] as? [String: Any] {
                    if let content = item["content"] as? [String: Any],
                        let token = Self.continuationItemToken(in: content)
                    {
                        if sectionNesting == 0 { feedToken = token } else { sectionToken = token }
                    } else if sectionNesting == 0 {
                        gridVideos += walkShelfContents(dict)
                    }
                    return
                }
                // Log any richSectionRenderer whose inner content is not a richShelfRenderer
                // (ads and promos often appear as richSectionRenderer wrapping a non-shelf renderer)
                if let section = dict["richSectionRenderer"] as? [String: Any],
                    let content = section["content"] as? [String: Any]
                {
                    let contentKeys = content.keys.sorted()
                    let isAd = contentKeys.contains(where: { adRendererKeys.contains($0) })
                    if isAd {
                        tubeLog.debug(
                            "walk: skipping ad richSectionRenderer content keys=\(contentKeys, privacy: .public)")
                    } else if !contentKeys.contains("richShelfRenderer") {
                        tubeLog.notice(
                            "walk: unrecognised richSectionRenderer — add key to adRendererKeys if it is an ad\nkeys=\(contentKeys, privacy: .public)\nJSON=\(dumpJSON(content), privacy: .public)"
                        )
                    }
                    if !isAd {
                        sectionNesting += 1
                        for value in dict.values { walk(value, depth: depth + 1) }
                        sectionNesting -= 1
                    }
                    return
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }

        walk(json)

        if rows.isEmpty {
            // No shelves found — fall back to flat parse
            if let flat = try? parseVideoGroup(from: json, title: BrowseSection.SectionType.home.defaultTitle) {
                return [flat]
            }
        } else {
            if !gridVideos.isEmpty {
                let title = BrowseSection.SectionType.home.defaultTitle
                rows.insert(VideoGroup(title: title, videos: gridVideos, layout: .row), at: 0)
            }
            // Attach continuation to the last row so BrowseViewModel can paginate
            if let token = feedToken ?? sectionToken { rows[rows.count - 1].nextPageToken = token }
        }

        return rows
    }

    /// The token of `dict["continuationItemRenderer"]`'s continuation command, if any.
    static func continuationItemToken(in dict: [String: Any]) -> String? {
        let item = dict["continuationItemRenderer"] as? [String: Any]
        let endpoint = item?["continuationEndpoint"] as? [String: Any]
        return (endpoint?["continuationCommand"] as? [String: Any])?["token"] as? String
    }
}
