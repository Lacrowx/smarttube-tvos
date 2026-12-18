import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

extension InnerTubeAPI {
    // MARK: – TVHTML5 tileRenderer parser (Android TileItem methodology)
    // Mirrors: TileItem.getVideoId(), getTitle(), getThumbnails(), getBadgeText(), getChannelId()
    nonisolated func parseTileRenderer(_ tile: [String: Any]) -> Video? {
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
        let duration = lengthText.flatMap(YouTubeText.duration)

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
                    if let date = YouTubeText.relativeDate(str) {
                        publishedTimeText = YouTubeText.spellingOutRelativeDate(str)
                        tubeLog.debug(
                            "tileRenderer id=\(videoId, privacy: .public) publishedTimeText='\(str, privacy: .public)'")
                        return date
                    }
                    // Upcoming/scheduled: "Scheduled for 5/27/26, 4:00 PM"
                    if let date = YouTubeText.scheduledDate(str) {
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
                        if let count = YouTubeText.viewCount(str) { return count }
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
}
