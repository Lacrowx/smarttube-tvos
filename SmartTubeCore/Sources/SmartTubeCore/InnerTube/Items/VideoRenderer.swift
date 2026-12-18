import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

extension InnerTubeAPI {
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

    /// Whether a `videoRenderer` or `playlistVideoRenderer` is a Short. Only videos that fit
    /// `ShortsLength` (or of unknown length) can be: YouTube sometimes attaches Shorts signals to
    /// regular videos (also published as a Short, shown in Shorts-adjacent shelves, or with a
    /// portrait thumbnail such as a trailer). Any one signal is enough:
    /// - `reelWatchEndpoint` in `navigationEndpoint` (home, search, most feeds);
    /// - the `SHORTS` time-status overlay (the subscriptions feed often has only this);
    /// - `ustreamerConfig == "GgIIBQ=="` (TV subs/history tiles), as in `parseTileRenderer`;
    /// - a portrait thumbnail (height > width), as in `parseTileRenderer`.
    nonisolated func isShortVideoRenderer(_ renderer: [String: Any], duration: TimeInterval?) -> Bool {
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
}
