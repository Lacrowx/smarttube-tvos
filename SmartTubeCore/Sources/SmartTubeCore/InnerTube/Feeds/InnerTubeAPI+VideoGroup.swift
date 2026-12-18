import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

extension InnerTubeAPI {
    // MARK: - Testing hooks

    /// Internal accessor so unit tests can exercise the JSON parser without a live network.
    nonisolated func parseVideoGroupForTesting(_ json: [String: Any], title: String?) throws -> VideoGroup {
        try parseVideoGroup(from: json, title: title)
    }

    /// Internal accessor so unit tests can exercise the multi-shelf home row parser without a live network.
    nonisolated func parseVideoGroupRowsForTesting(_ json: [String: Any]) -> [VideoGroup] {
        parseVideoGroupRows(from: json)
    }

    // MARK: - Flat video group parser

    nonisolated func parseVideoGroup(from json: [String: Any], title: String?) throws -> VideoGroup {
        var videos: [Video] = []
        // A shelf's own token only pages that shelf sideways; the feed's token wins.
        var (nextPageToken, shelfPageToken): (String?, String?) = (nil, nil)
        var shelfNesting = 0
        func noteToken(_ token: String) {
            if shelfNesting == 0 { nextPageToken = token } else { shelfPageToken = token }
        }
        func walkShelf(_ obj: Any, depth: Int) {
            shelfNesting += 1
            walk(obj, depth: depth)
            shelfNesting -= 1
        }
        // Tracks the approximate watched/published date from section group headers.
        // History (and similar sections) use itemSectionRenderer with a header title
        // like "Today", "Yesterday", "This week" that is the closest available date
        // when the tile metadata lines contain no relative date string.
        var currentSectionDate: Date?
        // Diagnostic counters for unknown/skipped renderers — logged at the end.
        var rendererHits: [String: Int] = [:]
        var rendererMisses: [String: Int] = [:]

        // Renderers handled: WEB (videoRenderer, richItemRenderer, compactVideoRenderer), WEB grid
        // (gridVideoRenderer) and TVHTML5 tileRenderer (subs/history/home on the TV client).
        func walk(_ obj: Any, depth: Int = 0) {
            // Limit recursion depth to guard against unbounded/cyclic structures, while still
            // covering all known YouTube structures: WEB client reaches depth ~6, TVHTML5
            // home/history reach depth ~8, and the real FEsubscriptions response — which wraps
            // every tileRenderer inside an extra tvSecondaryNavRenderer/tvSecondaryNavSectionRenderer
            // "tabs" layer (one tab per subscribed channel) — needs depth 13 to reach tileRenderer.
            // 16 leaves a little headroom above that.
            guard depth < 16 else {
                tubeLog.warning("parseVideoGroup: walk depth limit (16) reached — skipping subtree")
                return
            }
            if let dict = obj as? [String: Any] {
                // TVHTML5 gridRenderer stores its continuation in
                // gridRenderer.continuations[0].nextContinuationData.continuation.
                // Check this independently of the renderer dispatch below so we still
                // recurse into gridRenderer.items to collect the video tiles.
                if let continuations = dict["continuations"] as? [[String: Any]],
                    let token = continuations.first
                        .flatMap({ $0["nextContinuationData"] as? [String: Any] })
                        .flatMap({ $0["continuation"] as? String })
                {
                    noteToken(token)
                }

                // TVHTML5 top-level browse response wrapper — jump straight to content.
                // tvBrowseRenderer wraps everything inside a deep nav/surface stack
                // (tvSecondaryNavRenderer → tvSecondaryNavSectionRenderer → tabRenderer →
                //  tvSurfaceContentRenderer → sectionListRenderer) that adds ~15 levels of
                // depth before reaching the first tileRenderer. Pass-through each wrapper
                // so we don't burn depth budget on structural-only nodes.
                if let r = dict["tvBrowseRenderer"] as? [String: Any] {
                    walk(r["content"] as Any, depth: depth + 1)
                    return
                }
                if let r = dict["tvSecondaryNavRenderer"] as? [String: Any] {
                    walk(r["sections"] as Any, depth: depth + 1)
                    return
                }
                if let r = dict["tvSecondaryNavSectionRenderer"] as? [String: Any] {
                    walk(r["tabs"] as Any, depth: depth + 1)
                    return
                }
                if let r = dict["tabRenderer"] as? [String: Any] {
                    walk(r["content"] as Any, depth: depth + 1)
                    return
                }
                if let r = dict["tvSurfaceContentRenderer"] as? [String: Any] {
                    walk(r["content"] as Any, depth: depth + 1)
                    return
                }
                if let r = dict["sectionListRenderer"] as? [String: Any] {
                    if let continuations = r["continuations"] as? [[String: Any]],
                        let token = continuations.first
                            .flatMap({ $0["nextContinuationData"] as? [String: Any] })
                            .flatMap({ $0["continuation"] as? String })
                    {
                        noteToken(token)
                    }
                    walk(r["contents"] as Any, depth: depth + 1)
                    return
                }
                if let r = dict["shelfRenderer"] as? [String: Any] {
                    // Extract shelf-level continuation if present (used only without a feed token).
                    if let contToken = (r["continuations"] as? [[String: Any]])?.first
                        .flatMap({ $0["nextContinuationData"] as? [String: Any] })
                        .flatMap({ $0["continuation"] as? String })
                    {
                        shelfPageToken = contToken
                    }
                    walkShelf(r["content"] as Any, depth: depth + 1)
                    return
                }
                if let r = dict["horizontalListRenderer"] as? [String: Any] {
                    // Extract continuation from horizontalListRenderer.continuations if present
                    // (a shelf's, so used only without a feed token).
                    if let contToken = (r["continuations"] as? [[String: Any]])?.first
                        .flatMap({ $0["nextContinuationData"] as? [String: Any] })
                        .flatMap({ $0["continuation"] as? String })
                    {
                        shelfPageToken = contToken
                    }
                    walkShelf(r["items"] as Any, depth: depth + 1)
                    return
                }
                // WEB shelves: a continuation inside one pages the shelf, not the feed.
                if let r = (dict["richShelfRenderer"] ?? dict["reelShelfRenderer"]) as? [String: Any] {
                    walkShelf(r, depth: depth + 1)
                    return
                }

                // TVHTML5 History groups tiles under itemSectionRenderer with a date
                // header ("Today", "Yesterday", "This week", …). Capture that header
                // and apply it as a fallback publishedAt for tiles with no explicit date.
                if let sectionRenderer = dict["itemSectionRenderer"] as? [String: Any] {
                    let prevDate = currentSectionDate
                    if let header = sectionRenderer["header"] as? [String: Any] {
                        let headerTitle = extractSectionTitle(from: header)
                        currentSectionDate = headerTitle.flatMap(YouTubeText.sectionDate)
                        tubeLog.debug(
                            "parseVideoGroup: section '\(headerTitle ?? "nil", privacy: .public)' → date=\(currentSectionDate != nil ? "yes" : "nil", privacy: .public)"
                        )
                    }
                    walk(sectionRenderer["contents"] as Any, depth: depth + 1)
                    currentSectionDate = prevDate
                    return
                }

                if let (key, result) = Self.videoItem(in: JSONNode(dict)) {
                    if var video = try? result.get() {
                        if video.publishedAt == nil { video.publishedAt = currentSectionDate }
                        videos.append(video)
                        rendererHits[key, default: 0] += 1
                    } else {
                        rendererMisses[key, default: 0] += 1
                    }
                } else if let renderer = dict["richItemRenderer"] as? [String: Any],
                    let content = renderer["content"] as? [String: Any]
                {
                    if let (key, result) = Self.videoItem(in: JSONNode(content)) {
                        if var video = try? result.get() {
                            if video.publishedAt == nil { video.publishedAt = currentSectionDate }
                            videos.append(video)
                            rendererHits["richItem/\(key)", default: 0] += 1
                        } else {
                            rendererMisses["richItem/\(key)", default: 0] += 1
                        }
                    } else if let token = Self.continuationItemToken(in: content) {
                        // Continuation token nested inside richItemRenderer
                        noteToken(token)
                    } else {
                        // Unknown richItemRenderer content type — log keys once, then recurse
                        let unknownKeys = content.keys.sorted().joined(separator: ",")
                        tubeLog.notice(
                            "parseVideoGroup: unknown richItem content keys: [\(unknownKeys, privacy: .public)]")
                        rendererMisses["richItem/unknown", default: 0] += 1
                        for value in content.values { walk(value, depth: depth + 1) }
                    }
                } else if let token = Self.continuationItemToken(in: dict) {
                    noteToken(token)
                } else {
                    for value in dict.values { walk(value, depth: depth + 1) }
                }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }

        walk(json)
        let shortsCount = videos.filter { $0.isShort }.count
        let hitsDesc = rendererHits.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" }.joined(
            separator: " ")
        let missDesc = rendererMisses.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" }.joined(
            separator: " ")
        tubeLog.notice(
            "parseVideoGroup '\(title ?? "nil", privacy: .public)' → \(videos.count, privacy: .public) videos (\(videos.count - shortsCount, privacy: .public) regular, \(shortsCount, privacy: .public) shorts), nextPage=\((nextPageToken ?? shelfPageToken) != nil ? "yes" : "no", privacy: .public) | hits: \(hitsDesc.isEmpty ? "none" : hitsDesc, privacy: .public) | misses: \(missDesc.isEmpty ? "none" : missDesc, privacy: .public)"
        )
        return VideoGroup(title: title, videos: videos, nextPageToken: nextPageToken ?? shelfPageToken)
    }
}
