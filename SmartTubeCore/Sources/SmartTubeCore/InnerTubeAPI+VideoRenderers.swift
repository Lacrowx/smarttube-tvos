import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Video renderer parsers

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
                        currentSectionDate = headerTitle.flatMap { parseSectionDate($0) }
                        tubeLog.debug(
                            "parseVideoGroup: section '\(headerTitle ?? "nil", privacy: .public)' → date=\(currentSectionDate != nil ? "yes" : "nil", privacy: .public)"
                        )
                    }
                    walk(sectionRenderer["contents"] as Any, depth: depth + 1)
                    currentSectionDate = prevDate
                    return
                }

                if let (key, video) = videoItem(in: dict) {
                    if var video {
                        if video.publishedAt == nil { video.publishedAt = currentSectionDate }
                        videos.append(video)
                        rendererHits[key, default: 0] += 1
                    } else {
                        rendererMisses[key, default: 0] += 1
                    }
                } else if let renderer = dict["richItemRenderer"] as? [String: Any],
                    let content = renderer["content"] as? [String: Any]
                {
                    if let (key, video) = videoItem(in: content) {
                        if var video {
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

    // MARK: - Item renderers

    /// A feed item renderer that parses into a `Video`.
    struct VideoItemRenderer: Sendable {
        let key: String
        let parse: @Sendable (InnerTubeAPI, [String: Any]) -> Video?
    }

    /// Every item renderer that parses into a `Video`, in lookup order. `parseVideoGroup`, the
    /// Home shelf walker (`parseVideoGroupRows`) and `parseRelatedVideos` all find items here,
    /// so a new renderer type is added in this one place.
    static let videoItemRenderers: [VideoItemRenderer] = [
        // TVHTML5 (subs, history, home) — Android ItemWrapper.tileRenderer
        VideoItemRenderer(key: "tileRenderer") { $0.parseTileRenderer($1) },
        VideoItemRenderer(key: "videoRenderer") { $0.parseVideoRenderer($1) },
        VideoItemRenderer(key: "gridVideoRenderer") { $0.parseVideoRenderer($1) },
        VideoItemRenderer(key: "reelItemRenderer") { $0.parseReelItemRenderer($1) },
        VideoItemRenderer(key: "compactVideoRenderer") { $0.parseVideoRenderer($1) },
        // WEB VL<playlistId> browse (BUG-012: its own parser for shortBylineText/shortViewCountText)
        VideoItemRenderer(key: "playlistVideoRenderer") { $0.parsePlaylistVideoRenderer($1) },
        // WEB home v2, related videos (LockupItem in Android)
        VideoItemRenderer(key: "lockupViewModel") { $0.parseLockupViewModel($1) },
        // WEB search results: Shorts inside reelShelfRenderer items (2026-05-28)
        VideoItemRenderer(key: "shortsLockupViewModel") { $0.parseShortsLockupViewModel($1) },
    ]

    /// The item renderer in `dict` from `videoItemRenderers`: its key and its video (nil when it
    /// doesn't parse). nil when `dict` holds none of them.
    nonisolated func videoItem(in dict: [String: Any]) -> (key: String, video: Video?)? {
        for renderer in Self.videoItemRenderers {
            if let value = dict[renderer.key] as? [String: Any] {
                return (renderer.key, renderer.parse(self, value))
            }
        }
        return nil
    }

    // MARK: - Shared members-only detection
    //
    // Shared by parseTileRenderer and parsePlaylistVideoRenderer so members-only videos are dropped from both
    // renderer shapes.
    nonisolated private func isMembersOnlyVideo(overlays: [[String: Any]]?, badges: [[String: Any]]?) -> Bool {
        if overlays?.contains(where: { $0["thumbnailOverlayMembershipBadgeRenderer"] != nil }) == true {
            return true
        }
        if let badges {
            return badges.contains { badge in
                guard let meta = badge["metadataBadgeRenderer"] as? [String: Any] else { return false }
                let iconType = (meta["icon"] as? [String: Any])?["iconType"] as? String ?? ""
                let label = meta["label"] as? String ?? ""
                return iconType.hasPrefix("MEMBERS") || label.lowercased().contains("member")
            }
        }
        return false
    }

    // MARK: – TVHTML5 tileRenderer parser (Android TileItem methodology)
    // Mirrors: TileItem.getVideoId(), getTitle(), getThumbnails(), getBadgeText(), getChannelId()
    nonisolated private func parseTileRenderer(_ tile: [String: Any]) -> Video? {
        // Ads and other tile types (nil or non-video contentType) are dropped and logged.
        // TILE_CONTENT_TYPE_REEL is accepted too: TV tiles for Shorts use it.
        let contentType = tile["contentType"] as? String
        switch contentType {
        case "TILE_CONTENT_TYPE_VIDEO", "TILE_CONTENT_TYPE_REEL":
            break  // accepted
        default:
            if let ct = contentType {
                tubeLog.notice("parseTileRenderer: dropping tile contentType=\(ct, privacy: .public)")
            }
            return nil
        }

        // Newer TVHTML5 history/subs responses sometimes nest it under innertubeCommand, or use
        // navigationEndpoint instead of onSelectCommand — try all three paths so regular history
        // videos are not silently dropped (leaving only reelItemRenderer Shorts visible).
        let onSelectCommand = tile["onSelectCommand"] as? [String: Any]
        let navigationEndpoint = tile["navigationEndpoint"] as? [String: Any]
        // videoId resolution order (most to least common in TVHTML5 history/subs responses):
        // 1. onSelectCommand.watchEndpoint.videoId              — classic path
        // 2. onSelectCommand.reelWatchEndpoint.videoId          — Shorts in TV subs/history feed
        // 3. onSelectCommand.innertubeCommand.watchEndpoint.videoId — newer TV variant
        // 4. onSelectCommand.innertubeCommand.reelWatchEndpoint.videoId — nested Shorts variant
        // 5. navigationEndpoint.watchEndpoint.videoId           — another TV variant
        // 6. navigationEndpoint.reelWatchEndpoint.videoId       — nav-level Shorts variant
        // 7. tile.contentId                                     — confirmed by live log: TVHTML5
        //    history tiles with commandExecutorCommand store the id directly here
        let reelWatchEndpoint: [String: Any]? = {
            if let ep = onSelectCommand?["reelWatchEndpoint"] as? [String: Any] { return ep }
            if let inner = onSelectCommand?["innertubeCommand"] as? [String: Any],
                let ep = inner["reelWatchEndpoint"] as? [String: Any]
            {
                return ep
            }
            if let ep = navigationEndpoint?["reelWatchEndpoint"] as? [String: Any] { return ep }
            if let inner = navigationEndpoint?["innertubeCommand"] as? [String: Any],
                let ep = inner["reelWatchEndpoint"] as? [String: Any]
            {
                return ep
            }
            return nil
        }()
        let watchEndpoint: [String: Any]? = {
            if let ep = onSelectCommand?["watchEndpoint"] as? [String: Any] { return ep }
            if let inner = onSelectCommand?["innertubeCommand"] as? [String: Any],
                let ep = inner["watchEndpoint"] as? [String: Any]
            {
                return ep
            }
            if let ep = navigationEndpoint?["watchEndpoint"] as? [String: Any] { return ep }
            return nil
        }()
        guard
            let videoId = reelWatchEndpoint?["videoId"] as? String
                ?? watchEndpoint?["videoId"] as? String
                ?? (tile["contentId"] as? String)
        else {
            return nil
        }

        // setVideoId: the playlist-entry token (not the video ID); removal from Watch Later needs it. TV tiles
        // only nest it as `playlistSetVideoId`, else search the tile (Watch Later tiles may not name a playlist).
        let setVideoId =
            watchEndpoint?["playlistSetVideoId"] as? String
            ?? reelWatchEndpoint?["playlistSetVideoId"] as? String
            ?? Self.findPlaylistEntryToken(in: tile)

        // title: metadata.tileMetadataRenderer.title — Android: TileItem.getTitle()
        let tileMetadata = (tile["metadata"] as? [String: Any])?["tileMetadataRenderer"] as? [String: Any]
        let title = (tileMetadata?["title"] as? [String: Any]).flatMap { extractText($0) } ?? ""

        // channelTitle: first line of tileMetadataRenderer.lines[0].lineRenderer.items[0].lineItemRenderer.text
        // Android TileItem.getUserName() = null, but we attempt best-effort extraction from lines
        let channelTitle: String = {
            guard let lines = tileMetadata?["lines"] as? [[String: Any]],
                let firstLine = lines.first,
                let lineRenderer = firstLine["lineRenderer"] as? [String: Any],
                let items = lineRenderer["items"] as? [[String: Any]],
                let firstItem = items.first,
                let lineItemRenderer = firstItem["lineItemRenderer"] as? [String: Any],
                let text = lineItemRenderer["text"] as? [String: Any]
            else { return "" }
            return extractText(text) ?? ""
        }()

        let channelId = Self.tileChannelId(tile, watchEndpoint: watchEndpoint)

        // thumbnail: header.tileHeaderRenderer.thumbnail.thumbnails — Android: TileItem.getThumbnails()
        let tileHeader = (tile["header"] as? [String: Any])?["tileHeaderRenderer"] as? [String: Any]
        let thumbnails = (tileHeader?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let thumbURL = thumbnails?.last.flatMap { $0["url"] as? String }.flatMap { URL(string: $0) }

        // duration: header.tileHeaderRenderer.thumbnailOverlays[].thumbnailOverlayTimeStatusRenderer.text
        // Android: TileItem.getBadgeText()
        let overlays = tileHeader?["thumbnailOverlays"] as? [[String: Any]]
        let lengthText = overlays?.compactMap {
            ($0["thumbnailOverlayTimeStatusRenderer"] as? [String: Any]).flatMap {
                ($0["text"] as? [String: Any]).flatMap { extractText($0) }
            }
        }.first
        let duration = lengthText.flatMap { parseDuration($0) }

        // percentWatched: thumbnailOverlays[].thumbnailOverlayResumePlaybackRenderer.percentDurationWatched
        // (same path as WEB, used for watch-again resume)
        let watchProgress: Double? = overlays?.compactMap {
            ($0["thumbnailOverlayResumePlaybackRenderer"] as? [String: Any])
                .flatMap { $0["percentDurationWatched"] as? Double }
        }.first.map { $0 / 100.0 }

        // isLive: thumbnailOverlay style == "LIVE" — Android: TileItem.isLive()
        let isLive =
            overlays?.contains {
                ($0["thumbnailOverlayTimeStatusRenderer"] as? [String: Any])?["style"] as? String == "LIVE"
            } ?? false

        // isShorts: style == "TILE_STYLE_YTLR_SHORTS" — Android: TileItem.isShorts()
        // Secondary signals (in priority order):
        //  • reelWatchEndpoint present on onSelectCommand/navigationEndpoint — definitive for Shorts
        //    tiles that carry neither TILE_STYLE_YTLR_SHORTS nor the overlay SHORTS style.
        //  • thumbnailOverlayTimeStatusRenderer.style == "SHORTS" — older TV subs feed fallback.
        //  • ustreamerConfig == "GgIIBQ==" — encodes proto(field3{field1:5}); value 5 is YouTube's
        //    CONTENT_TYPE_SHORTS hint embedded in the watchEndpoint. Observed on Shorts tiles that
        //    carry none of the other signals (TILE_STYLE_YTLR_DEFAULT, watchEndpoint not reel,
        //    landscape thumbnail). Regular videos carry value 1 ("GgIIAQ==") or omit the field.
        //  • Portrait thumbnail (height > width) — Shorts have 9:16 thumbnails; news/sports clips
        //    are always landscape 16:9, so this signal has zero false-positive risk for those.
        let isVerticalThumbnail =
            thumbnails?.contains {
                let w = ($0["width"] as? Int) ?? 0
                let h = ($0["height"] as? Int) ?? 0
                return h > w && w > 0
            } ?? false

        let ustreamerConfig = watchEndpoint?["ustreamerConfig"] as? String
        // GgIIBQ== encodes CONTENT_TYPE_SHORTS, but YouTube also attaches it to long-form
        // videos that appear in Shorts-adjacent shelves (subscription Shorts shelf, history,
        // home recommendations). Guard with the maximum Shorts length (`ShortsLength`)
        // so only genuine Shorts are matched. When duration is unknown (nil),
        // default to trusting the signal.
        let isUstreamerShorts = ustreamerConfig == "GgIIBQ==" && ShortsLength.fits(duration, unknown: true)

        let isShort =
            (tile["style"] as? String) == "TILE_STYLE_YTLR_SHORTS"
            || reelWatchEndpoint != nil
            || overlays?.contains {
                ($0["thumbnailOverlayTimeStatusRenderer"] as? [String: Any])?["style"] as? String == "SHORTS"
            } ?? false
            || isUstreamerShorts
            || (isVerticalThumbnail && ShortsLength.fits(duration, unknown: true))

        if isUstreamerShorts {
            tubeLog.debug(
                "tileRenderer isShort=true id=\(videoId, privacy: .public) signal=ustreamerConfig(\(ustreamerConfig ?? "", privacy: .public))"
            )
        }

        // Diagnostic: log every TV-feed tile's Short signals so Console shows exactly
        // which signals are (or aren't) present, even for non-Short tiles.
        let overlayStyle =
            overlays?.compactMap {
                ($0["thumbnailOverlayTimeStatusRenderer"] as? [String: Any])?["style"] as? String
            }.first ?? "nil"
        let durationStr = duration.map { Int($0).description } ?? "nil"
        tubeLog.debug(
            "tileRenderer id=\(videoId, privacy: .public) tileStyle=\(tile["style"] as? String ?? "nil", privacy: .public) reelEp=\(reelWatchEndpoint != nil, privacy: .public) overlayStyle=\(overlayStyle, privacy: .public) dur=\(durationStr, privacy: .public) vertThumb=\(isVerticalThumbnail, privacy: .public) ustreamerShorts=\(isUstreamerShorts, privacy: .public) → isShort=\(isShort, privacy: .public)"
        )

        // publishedAt: best-effort from tileMetadata lines (second line may contain "2 years ago")
        var publishedTimeText: String?
        var isUpcoming: Bool = false
        let publishedAt: Date? = {
            guard let lines = tileMetadata?["lines"] as? [[String: Any]], lines.count > 1 else { return nil }
            for line in lines.dropFirst() {
                guard let items = (line["lineRenderer"] as? [String: Any])?["items"] as? [[String: Any]] else {
                    continue
                }
                for item in items {
                    guard let text = (item["lineItemRenderer"] as? [String: Any])?["text"] as? [String: Any],
                        let str = extractText(text)
                    else { continue }
                    if let date = parseRelativeDate(str) {
                        publishedTimeText = spellingOutRelativeDate(str)
                        tubeLog.debug(
                            "tileRenderer id=\(videoId, privacy: .public) publishedTimeText='\(str, privacy: .public)'")
                        return date
                    }
                    // Upcoming/scheduled: "Scheduled for 5/27/26, 4:00 PM"
                    if let date = parseScheduledDate(str) {
                        publishedTimeText = str
                        isUpcoming = true
                        return date
                    }
                }
            }
            tubeLog.debug(
                "tileRenderer id=\(videoId, privacy: .public) publishedTimeText=nil (no date in tileMetadata)")
            return nil
        }()

        // Members-only: drop tiles for membership-gated content before they enter the feed.
        // YouTube surfaces these in home/subs/history but they are unplayable without a channel
        // membership. Three detection signals are checked in priority order:
        //  1. thumbnailOverlayMembershipBadgeRenderer present in tileHeader.thumbnailOverlays
        //  2. metadataBadgeRenderer with MEMBERS_ONLY icon or "member" label in tileMetadata.badges
        //  3. "Members only" text in any secondary tileMetadata line item (locale-aware fallback)
        // Signal 3 is a text fallback for locales that translate the badge label.
        let isMembersOnly: Bool = {
            if isMembersOnlyVideo(overlays: overlays, badges: tileMetadata?["badges"] as? [[String: Any]]) {
                return true
            }
            // Signal 3: secondary metadata line text (badge text shown next to channel name/date)
            if let lines = tileMetadata?["lines"] as? [[String: Any]], lines.count > 1 {
                for line in lines.dropFirst() {
                    guard let items = (line["lineRenderer"] as? [String: Any])?["items"] as? [[String: Any]] else {
                        continue
                    }
                    for item in items {
                        guard let lineItem = item["lineItemRenderer"] as? [String: Any] else { continue }
                        let text = (lineItem["text"] as? [String: Any]).flatMap { extractText($0) }
                        // Some tile responses encode the line item as a badge instead of text.
                        // Its label is a plain string, which extractText does not handle.
                        let badgeLabel =
                            ((lineItem["badge"] as? [String: Any])?["metadataBadgeRenderer"]
                            as? [String: Any])?["label"] as? String
                        guard let str = text ?? badgeLabel else { continue }
                        if str.lowercased().contains("members only") { return true }
                    }
                }
            }
            return false
        }()
        if isMembersOnly {
            tubeLog.notice("parseTileRenderer: dropping members-only tile id=\(videoId, privacy: .public)")
            return nil
        }

        return Video(
            id: videoId,
            title: title,
            channelTitle: channelTitle,
            channelId: channelId,
            thumbnailURL: thumbURL,
            duration: duration,
            viewCount: {
                // Row 1 typically holds "N views" or compact "1.2K views".
                guard let lines = tileMetadata?["lines"] as? [[String: Any]] else { return nil }
                for line in lines.dropFirst() {
                    guard let items = (line["lineRenderer"] as? [String: Any])?["items"] as? [[String: Any]] else {
                        continue
                    }
                    for item in items {
                        guard let text = (item["lineItemRenderer"] as? [String: Any])?["text"] as? [String: Any],
                            let str = extractText(text)
                        else { continue }
                        if let count = extractViewCount(str) { return count }
                    }
                }
                return nil
            }(),
            publishedAt: publishedAt,
            publishedTimeText: publishedTimeText,
            isLive: isLive,
            isUpcoming: isUpcoming,
            isShort: isShort,
            watchProgress: watchProgress,
            setVideoId: setVideoId,
            badges: [],
            feedbackPanel: FeedbackPanelRef.parse(fromTile: tile)
        )
    }

    /// A tile's channel: in its watchEndpoint, else the "Go to channel" item of its long-press menu,
    /// else the @handle in that menu's subtitle ("ChannelName • @handle"). The TV home feed's tiles
    /// have none of them, only a panel to load (`FeedbackPanelRef`, `VideoChannelStore`).
    nonisolated static func tileChannelId(_ tile: [String: Any], watchEndpoint: [String: Any]?) -> String? {
        if let id = watchEndpoint?["channelId"] as? String { return id }
        let onSelectCommand = tile["onSelectCommand"] as? [String: Any]
        if let id = (onSelectCommand?["browseEndpoint"] as? [String: Any])?["browseId"] as? String { return id }
        guard let showMenu = (tile["onLongPressCommand"] as? [String: Any])?["showMenuCommand"] as? [String: Any]
        else { return nil }
        let menu = (showMenu["menu"] as? [String: Any])?["menuRenderer"] as? [String: Any]
        for item in menu?["items"] as? [[String: Any]] ?? [] {
            let endpoint = (item["menuNavigationItemRenderer"] as? [String: Any])?["navigationEndpoint"]
            if let id = channelBrowseId(in: endpoint) { return id }
        }
        guard let subtitle = (showMenu["subtitle"] as? [String: Any])?["simpleText"] as? String,
            let atIndex = subtitle.firstIndex(of: "@")
        else { return nil }
        return subtitle[atIndex...].components(separatedBy: .whitespacesAndNewlines).first
    }

    /// The `UC…` ID of a command that opens a channel.
    nonisolated static func channelBrowseId(in command: Any?) -> String? {
        let browseEndpoint = (command as? [String: Any])?["browseEndpoint"] as? [String: Any]
        guard let id = browseEndpoint?["browseId"] as? String, id.hasPrefix("UC") else { return nil }
        return id
    }

    /// Depth-limited search for a playlist-entry token (`playlistSetVideoId` or `setVideoId`)
    /// anywhere in a renderer dictionary. Both keys only ever identify a playlist entry, so the
    /// first string value found is the entry this renderer represents.
    static func findPlaylistEntryToken(in value: Any, depth: Int = 0) -> String? {
        guard depth < 12 else { return nil }
        if let dict = value as? [String: Any] {
            for key in ["playlistSetVideoId", "setVideoId"] {
                if let token = dict[key] as? String, !token.isEmpty { return token }
            }
            for child in dict.values {
                if let token = findPlaylistEntryToken(in: child, depth: depth + 1) { return token }
            }
        } else if let array = value as? [Any] {
            for child in array {
                if let token = findPlaylistEntryToken(in: child, depth: depth + 1) { return token }
            }
        }
        return nil
    }

    // MARK: – Shorts reelItemRenderer parser
    nonisolated func parseReelItemRenderer(_ r: [String: Any]) -> Video? {
        guard let videoId = r["videoId"] as? String else { return nil }
        let title = (r["headline"] as? [String: Any]).flatMap { extractText($0) } ?? ""
        let thumbnails = (r["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let thumbURL = thumbnails?.last.flatMap { $0["url"] as? String }.flatMap { URL(string: $0) }

        // channelTitle: ownerText or shortBylineText — for collab videos YouTube
        // renders multiple runs ("Inequality Media and Robert Reich"). Take only the
        // first run that has a navigationEndpoint (the primary/uploading channel) so
        // video cards show the uploader name rather than the full collab string (#118).
        let channelTitle: String = {
            let ownerDict = (r["ownerText"] as? [String: Any]) ?? (r["shortBylineText"] as? [String: Any])
            if let runs = ownerDict?["runs"] as? [[String: Any]],
                let first = runs.first(where: { $0["navigationEndpoint"] != nil }),
                let text = first["text"] as? String
            {
                return text
            }
            return ownerDict.flatMap { extractText($0) } ?? ""
        }()

        // channelId: navigationEndpoint.reelWatchEndpoint.channelId (primary)
        // or ownerText/shortBylineText runs[0].navigationEndpoint.browseEndpoint.browseId (fallback)
        let channelId: String? = {
            if let channelId = (r["navigationEndpoint"] as? [String: Any])
                .flatMap({ ($0["reelWatchEndpoint"] as? [String: Any])?["channelId"] as? String })
            {
                return channelId
            }
            let sourceKey = r["ownerText"] != nil ? "ownerText" : "shortBylineText"
            guard let runs = (r[sourceKey] as? [String: Any])?["runs"] as? [[String: Any]],
                let first = runs.first,
                let nav = first["navigationEndpoint"] as? [String: Any],
                let browse = nav["browseEndpoint"] as? [String: Any]
            else { return nil }
            return browse["browseId"] as? String
        }()

        return Video(
            id: videoId, title: title, channelTitle: channelTitle, channelId: channelId,
            thumbnailURL: thumbURL, duration: nil,
            viewCount: {
                let vcText = (r["viewCountText"] as? [String: Any]).flatMap { extractText($0) }
                return vcText.flatMap { extractNumber($0) }
            }(),
            isLive: false, isShort: true, hasPortraitThumbnail: true, badges: []
        )
    }

    // MARK: – WEB videoRenderer parser
    nonisolated func parseVideoRenderer(_ r: [String: Any]) -> Video? {
        guard let videoId = r["videoId"] as? String else { return nil }
        let title =
            (r["title"] as? [String: Any]).flatMap { extractText($0) }
            ?? (r["headline"] as? [String: Any]).flatMap { extractText($0) }
            ?? ""
        let channelTitle =
            (r["ownerText"] as? [String: Any]).flatMap { extractText($0) }
            ?? (r["shortBylineText"] as? [String: Any]).flatMap { extractText($0) }
            ?? ""

        // channelId: ownerText (videoRenderer) or shortBylineText (gridVideoRenderer)
        let channelId: String? = {
            let sourceKey = r["ownerText"] != nil ? "ownerText" : "shortBylineText"
            guard let runs = (r[sourceKey] as? [String: Any])?["runs"] as? [[String: Any]],
                let first = runs.first,
                let nav = first["navigationEndpoint"] as? [String: Any],
                let browse = nav["browseEndpoint"] as? [String: Any]
            else { return nil }
            return browse["browseId"] as? String
        }()

        let thumbnails = (r["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let thumbURL = thumbnails?.last.flatMap { $0["url"] as? String }.flatMap { URL(string: $0) }

        // duration: lengthText (videoRenderer) or thumbnailOverlays[N].thumbnailOverlayTimeStatusRenderer.text (gridVideoRenderer)
        let lengthText: String? =
            (r["lengthText"] as? [String: Any]).flatMap { extractText($0) }
            ?? (r["thumbnailOverlays"] as? [[String: Any]])?
            .compactMap { ($0["thumbnailOverlayTimeStatusRenderer"] as? [String: Any])?["text"] as? [String: Any] }
            .first.flatMap { extractText($0) }
        let duration = lengthText.flatMap { parseDuration($0) }

        let viewCountText =
            (r["viewCountText"] as? [String: Any]).flatMap { extractText($0) }
            // shortViewCountText when viewCountText is absent (some locales/auth configs).
            ?? (r["shortViewCountText"] as? [String: Any]).flatMap { extractText($0) }
        let viewCount =
            viewCountText.flatMap { extractNumber($0) }
            // Further fallback: direct integer field (rare, but present in some compact API responses).
            ?? r["viewCount"] as? Int

        let isLive =
            (r["badges"] as? [[String: Any]])?.contains {
                (($0["metadataBadgeRenderer"] as? [String: Any])?["style"] as? String) == "BADGE_STYLE_TYPE_LIVE_NOW"
            } ?? false

        let isShort = isShortVideoRenderer(r, duration: duration)
        if isShort {
            let signal: String
            if let nav = r["navigationEndpoint"] as? [String: Any], nav["reelWatchEndpoint"] != nil {
                signal = "reelWatchEndpoint"
            } else {
                let hasShortOverlay =
                    (r["thumbnailOverlays"] as? [[String: Any]])?.contains {
                        ($0["thumbnailOverlayTimeStatusRenderer"] as? [String: Any])?["style"] as? String == "SHORTS"
                    } ?? false
                signal = hasShortOverlay ? "overlayStyle" : "ustreamerConfig/verticalThumb"
            }
            tubeLog.debug(
                "videoRenderer isShort=true id=\(videoId, privacy: .public) signal=\(signal, privacy: .public) duration=\(Int(duration ?? -1))"
            )
        }

        let badges =
            (r["badges"] as? [[String: Any]])?.compactMap {
                ($0["metadataBadgeRenderer"] as? [String: Any])?["label"] as? String
            } ?? []

        let watchProgress: Double? = (r["thumbnailOverlays"] as? [[String: Any]])?
            .compactMap {
                ($0["thumbnailOverlayResumePlaybackRenderer"] as? [String: Any])
                    .flatMap { $0["percentDurationWatched"] as? Double }
            }
            .first.map { $0 / 100.0 }

        // Parse feed feedback tokens keyed by icon type from the video's menuRenderer.
        // All three actions share the /feedback endpoint — only the token differs.
        let feedbackTokens: [String: String] = {
            guard let menu = r["menu"] as? [String: Any],
                let mr = menu["menuRenderer"] as? [String: Any],
                let items = mr["items"] as? [[String: Any]]
            else { return [:] }
            var result: [String: String] = [:]
            for item in items {
                guard let svc = item["menuServiceItemRenderer"] as? [String: Any],
                    let endpoint = svc["serviceEndpoint"] as? [String: Any],
                    let token = (endpoint["feedbackEndpoint"] as? [String: Any])?["feedbackToken"] as? String,
                    let iconType = (svc["icon"] as? [String: Any])?["iconType"] as? String
                else { continue }
                result[iconType] = token
            }
            return result
        }()

        let publishedTimeText: String? = (r["publishedTimeText"] as? [String: Any]).flatMap { extractText($0) }
        let publishedAt: Date? = publishedTimeText.flatMap { parseRelativeDate($0) }
        tubeLog.debug(
            "videoRenderer id=\(videoId, privacy: .public) published='\(publishedTimeText ?? "nil", privacy: .public)'")

        return Video(
            id: videoId,
            title: title,
            channelTitle: channelTitle,
            channelId: channelId,
            thumbnailURL: thumbURL,
            duration: duration,
            viewCount: viewCount,
            publishedAt: publishedAt,
            publishedTimeText: publishedTimeText,
            isLive: isLive,
            isShort: isShort,
            watchProgress: watchProgress,
            badges: badges,
            notInterestedToken: feedbackTokens["NOT_INTERESTED"],
            dontLikeToken: feedbackTokens["DISLIKE"],
            hideChannelToken: feedbackTokens["BLOCK_CHANNEL"]
        )
    }

    // MARK: – WEB playlistVideoRenderer parser (BUG-012 fix)
    // Playlist video items use shortBylineText/shortViewCountText instead of
    // ownerText/viewCountText which parseVideoRenderer expects.
    nonisolated private func parsePlaylistVideoRenderer(_ r: [String: Any]) -> Video? {
        guard let videoId = r["videoId"] as? String else { return nil }
        // Drop members-only videos here too: this renderer serves the same feeds as parseTileRenderer.
        if isMembersOnlyVideo(
            overlays: r["thumbnailOverlays"] as? [[String: Any]], badges: r["badges"] as? [[String: Any]]
        ) {
            tubeLog.notice("parsePlaylistVideoRenderer: dropping members-only video id=\(videoId, privacy: .public)")
            return nil
        }
        // The playlist-entry token needed to remove this exact item via ACTION_REMOVE_VIDEO
        // (see InnerTubeAPI+Social.swift's removeFromWatchLater — #122).
        let setVideoId = r["setVideoId"] as? String
        let title = (r["title"] as? [String: Any]).flatMap { extractText($0) } ?? ""

        let channelTitle =
            (r["shortBylineText"] as? [String: Any]).flatMap { extractText($0) }
            ?? (r["ownerText"] as? [String: Any]).flatMap { extractText($0) }
            ?? ""

        // channelId: from shortBylineText or ownerText runs[0].navigationEndpoint.browseEndpoint.browseId
        let channelId: String? = {
            let sourceKey = r["shortBylineText"] != nil ? "shortBylineText" : "ownerText"
            guard let runs = (r[sourceKey] as? [String: Any])?["runs"] as? [[String: Any]],
                let first = runs.first,
                let nav = first["navigationEndpoint"] as? [String: Any],
                let browse = nav["browseEndpoint"] as? [String: Any]
            else { return nil }
            return browse["browseId"] as? String
        }()

        let thumbnails = (r["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let thumbURL = thumbnails?.last.flatMap { $0["url"] as? String }.flatMap { URL(string: $0) }

        let lengthText = (r["lengthText"] as? [String: Any]).flatMap { extractText($0) }
        let duration = lengthText.flatMap { parseDuration($0) }

        let viewCountText =
            (r["shortViewCountText"] as? [String: Any]).flatMap { extractText($0) }
            ?? (r["viewCountText"] as? [String: Any]).flatMap { extractText($0) }
        let viewCount = viewCountText.flatMap { extractNumber($0) } ?? r["viewCount"] as? Int

        let watchProgress: Double? = (r["thumbnailOverlays"] as? [[String: Any]])?
            .compactMap {
                ($0["thumbnailOverlayResumePlaybackRenderer"] as? [String: Any])
                    .flatMap { $0["percentDurationWatched"] as? Double }
            }
            .first.map { $0 / 100.0 }

        // isShort: apply same 4 signals as parseVideoRenderer (BUG-019 fix).
        // playlistVideoRenderer items appear in Home, Subscriptions, and History feeds
        // and previously had isShort hard-coded to false, bypassing all hideShorts filtering.
        let isShort = isShortVideoRenderer(r, duration: duration)
        if isShort {
            tubeLog.debug(
                "playlistVideoRenderer isShort=true id=\(videoId, privacy: .public) duration=\(Int(duration ?? -1))")
        }

        let publishedTimeText: String? = (r["publishedTimeText"] as? [String: Any]).flatMap { extractText($0) }
        let publishedAt: Date? = publishedTimeText.flatMap { parseRelativeDate($0) }
        tubeLog.debug(
            "playlistVideoRenderer id=\(videoId, privacy: .public) publishedTimeText='\(publishedTimeText ?? "nil", privacy: .public)'"
        )

        return Video(
            id: videoId,
            title: title,
            channelTitle: channelTitle,
            channelId: channelId,
            thumbnailURL: thumbURL,
            duration: duration,
            viewCount: viewCount,
            publishedAt: publishedAt,
            publishedTimeText: publishedTimeText,
            isLive: false,
            isShort: isShort,
            watchProgress: watchProgress,
            setVideoId: setVideoId,
            badges: []
        )
    }

    /// Whether a `videoRenderer` or `playlistVideoRenderer` is a Short. Only videos that fit
    /// `ShortsLength` (or of unknown length) can be: YouTube sometimes attaches Shorts signals to
    /// regular videos (also published as a Short, shown in Shorts-adjacent shelves, or with a
    /// portrait thumbnail such as a trailer). Any one signal is enough:
    /// - `reelWatchEndpoint` in `navigationEndpoint` (home, search, most feeds);
    /// - the `SHORTS` time-status overlay (the subscriptions feed often has only this);
    /// - `ustreamerConfig == "GgIIBQ=="` (TV subs/history tiles), as in `parseTileRenderer`;
    /// - a portrait thumbnail (height > width), as in `parseTileRenderer`.
    nonisolated private func isShortVideoRenderer(_ renderer: [String: Any], duration: TimeInterval?) -> Bool {
        guard ShortsLength.fits(duration, unknown: true) else { return false }
        let navigationEndpoint = renderer["navigationEndpoint"] as? [String: Any]
        if navigationEndpoint?["reelWatchEndpoint"] != nil { return true }
        let hasShortOverlay =
            (renderer["thumbnailOverlays"] as? [[String: Any]])?.contains {
                ($0["thumbnailOverlayTimeStatusRenderer"] as? [String: Any])?["style"] as? String == "SHORTS"
            } ?? false
        if hasShortOverlay { return true }
        let watchEndpoint = navigationEndpoint?["watchEndpoint"] as? [String: Any]
        if watchEndpoint?["ustreamerConfig"] as? String == "GgIIBQ==" { return true }
        let thumbnails = (renderer["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        return thumbnails?.contains {
            let w = ($0["width"] as? Int) ?? 0
            let h = ($0["height"] as? Int) ?? 0
            return h > w && w > 0
        } ?? false
    }

    // MARK: - WEB shortsLockupViewModel parser
    // Used by WEB search responses for #shorts queries (and shelf results in general).
    // YouTube returns Shorts in a reelShelfRenderer → items[] → shortsLockupViewModel
    // structure instead of videoRenderer. The videoId, title, thumbnail, and view
    // count are all available without a secondary network request.
    //
    // Field mapping verified against live API response (2026-05-28):
    //   videoId:   onTap.innertubeCommand.reelWatchEndpoint.videoId
    //   title:     overlayMetadata.primaryText.content
    //   viewCount: overlayMetadata.secondaryText.content  (e.g. "3.3K views")
    //   thumbnail: onTap.innertubeCommand.reelWatchEndpoint.thumbnail.thumbnails[-1].url
    //              or thumbnailViewModel.image.sources[-1].url as fallback
    nonisolated func parseShortsLockupViewModel(_ r: [String: Any]) -> Video? {
        // videoId — from reelWatchEndpoint inside onTap.innertubeCommand
        guard let onTap = r["onTap"] as? [String: Any],
            let command = onTap["innertubeCommand"] as? [String: Any],
            let reelEp = command["reelWatchEndpoint"] as? [String: Any],
            let videoId = reelEp["videoId"] as? String,
            !videoId.isEmpty
        else { return nil }

        let title: String = {
            guard let overlay = r["overlayMetadata"] as? [String: Any],
                let primary = overlay["primaryText"] as? [String: Any],
                let content = primary["content"] as? String
            else { return "" }
            return content
        }()

        let viewCount: Int? = {
            guard let overlay = r["overlayMetadata"] as? [String: Any],
                let secondary = overlay["secondaryText"] as? [String: Any],
                let content = secondary["content"] as? String
            else { return nil }
            return extractNumber(content)
        }()

        let thumbURL: URL? = {
            if let thumbDict = reelEp["thumbnail"] as? [String: Any],
                let thumbs = thumbDict["thumbnails"] as? [[String: Any]],
                let urlStr = thumbs.last?["url"] as? String
            {
                return URL(string: urlStr)
            }
            // Fallback: thumbnailViewModel.image.sources[-1].url
            if let tvm = r["thumbnailViewModel"] as? [String: Any],
                let image = tvm["image"] as? [String: Any],
                let sources = image["sources"] as? [[String: Any]],
                let urlStr = sources.last?["url"] as? String
            {
                return URL(string: urlStr)
            }
            return nil
        }()

        tubeLog.debug(
            "shortsLockupViewModel id=\(videoId, privacy: .public) title=\(title.prefix(40), privacy: .public)")

        return Video(
            id: videoId,
            title: title,
            channelTitle: "",
            channelId: nil,
            thumbnailURL: thumbURL,
            duration: nil,  // not provided; isShort=true is the signal
            viewCount: viewCount,
            publishedAt: nil,
            publishedTimeText: nil,
            isLive: false,
            isShort: true,
            watchProgress: nil,
            badges: []
        )
    }
}
