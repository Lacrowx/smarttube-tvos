import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

extension InnerTubeAPI {
    // MARK: – WEB lockupViewModel parser (Android LockupItem methodology)
    // Mirrors: LockupItem.getVideoId(), getTitle(), getThumbnails() in CommonHelper.kt
    nonisolated func parseLockupViewModel(_ lockup: [String: Any]) -> Video? {
        // videoId: rendererContext.commandContext.onTap.innertubeCommand.{watchEndpoint|reelWatchEndpoint}.videoId
        // Shorts use reelWatchEndpoint; regular videos use watchEndpoint.
        guard let rendererContext = lockup["rendererContext"] as? [String: Any],
            let commandContext = rendererContext["commandContext"] as? [String: Any],
            let onTap = commandContext["onTap"] as? [String: Any],
            let innertubeCommand = onTap["innertubeCommand"] as? [String: Any]
        else { return nil }

        let reelEndpoint = innertubeCommand["reelWatchEndpoint"] as? [String: Any]
        let watchEndpoint = innertubeCommand["watchEndpoint"] as? [String: Any]
        guard
            let videoId = reelEndpoint?["videoId"] as? String
                ?? watchEndpoint?["videoId"] as? String
        else { return nil }
        // Playlists and Mixes are lockups too: their watchEndpoint opens the first video of
        // the list. They are not videos ("Mix – …" cards in Related and search).
        let thumbVM = (lockup["contentImage"] as? [String: Any])?["thumbnailViewModel"] as? [String: Any]
        if reelEndpoint == nil,
            !Self.isVideoLockup(lockup, watchEndpoint: watchEndpoint, hasVideoThumbnail: thumbVM != nil)
        {
            tubeLog.debug("lockupViewModel skipped: not a video id=\(videoId, privacy: .public)")
            return nil
        }

        // title: metadata.lockupMetadataViewModel.title
        // The field may be a TextViewModel ({"content": "…"}) in newer API responses,
        // or a legacy runs/simpleText dict handled by extractText.
        let lockupMeta = (lockup["metadata"] as? [String: Any])?["lockupMetadataViewModel"] as? [String: Any]
        let title: String = {
            guard let titleDict = lockupMeta?["title"] as? [String: Any] else { return "" }
            return titleDict["content"] as? String ?? extractText(titleDict) ?? ""
        }()

        // channelTitle + channelId: metadata.lockupMetadataViewModel.metadata.contentMetadataViewModel.metadataRows
        // The first row typically contains the channel name with a browseEndpoint for the channel.
        let metaContentVM = (lockupMeta?["metadata"] as? [String: Any])?["contentMetadataViewModel"] as? [String: Any]
        let metaRows = metaContentVM?["metadataRows"] as? [[String: Any]] ?? []

        let channelTitle: String = {
            guard let firstRow = metaRows.first,
                let parts = firstRow["metadataParts"] as? [[String: Any]],
                let firstPart = parts.first,
                let text = firstPart["text"] as? [String: Any]
            else { return "" }
            return text["content"] as? String ?? extractText(text) ?? ""
        }()

        // channelId: watchEndpoint.channelId (primary) or reelWatchEndpoint.channelId or
        // lockupMetadataViewModel.metadata.contentMetadataViewModel.metadataRows[].metadataParts[]
        //   .text.commandRuns[].onTap.innertubeCommand.browseEndpoint.browseId (fallback)
        let channelId: String? =
            (watchEndpoint?["channelId"] as? String)
            ?? (reelEndpoint?["channelId"] as? String)
            ?? {
                for row in metaRows {
                    guard let parts = row["metadataParts"] as? [[String: Any]] else { continue }
                    for part in parts {
                        guard let text = part["text"] as? [String: Any],
                            let commandRuns = text["commandRuns"] as? [[String: Any]]
                        else { continue }
                        for run in commandRuns {
                            guard let cmd = (run["onTap"] as? [String: Any])?["innertubeCommand"] as? [String: Any],
                                let browseId = (cmd["browseEndpoint"] as? [String: Any])?["browseId"] as? String,
                                browseId.hasPrefix("UC")
                            else { continue }
                            return browseId
                        }
                    }
                }
                return nil
            }()

        // thumbnail: contentImage.thumbnailViewModel.image.thumbnails
        let thumbnails = (thumbVM?["image"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let thumbURL = thumbnails?.last.flatMap { $0["url"] as? String }.flatMap { URL(string: $0) }

        // duration: the length badge on the thumbnail, contentImage.thumbnailViewModel.overlays,
        // as thumbnailOverlayBadgeViewModel.thumbnailBadges[] or (newer)
        // thumbnailBottomOverlayViewModel.badges[], each a thumbnailBadgeViewModel whose text
        // is "12:34". Badges like "LIVE" don't parse as a duration and are skipped.

        // isShort: only one signal currently (reelWatchEndpoint) — unlike parseVideoRenderer's
        // four signals. GitHub #41 ("Hide Shorts" still leaking through in Home/Subscriptions,
        // confirmed on 4.7) is suspected to be Shorts arriving here via a regular watchEndpoint
        // instead of reelWatchEndpoint, the same gap task #201/BUG-014 fixed for
        // parseVideoRenderer — but parseVideoRenderer's extra signals (overlay style,
        // ustreamerConfig, vertical thumbnail) all need a duration guard to avoid
        // misclassifying landscape videos with portrait thumbnails (task #201), and
        // lockupViewModel only has the thumbnail badge's duration, not yet checked against
        // real Shorts. Rather than ship an unguarded
        // (and therefore riskier) heuristic without a live sample to verify against, log
        // the cases that fall through so the next real occurrence gives a concrete renderer
        // shape to fix precisely.
        let isShort = reelEndpoint != nil
        if isShort {
            tubeLog.debug("lockupViewModel isShort=true id=\(videoId, privacy: .public) signal=reelWatchEndpoint")
        } else {
            // Only log the suspicious case (portrait thumbnail but not flagged as a
            // Short) rather than every regular video — keeps this from flooding the
            // log while still catching #41's likely failure mode.
            let isVerticalThumbnail =
                thumbnails?.contains {
                    let w = ($0["width"] as? Int) ?? 0
                    let h = ($0["height"] as? Int) ?? 0
                    return h > w && w > 0
                } ?? false
            if isVerticalThumbnail {
                tubeLog.notice(
                    "lockupViewModel isShort=false but has portrait thumbnail (#41 diagnostic) id=\(videoId, privacy: .public) thumbDims=\(thumbnails?.map { "\($0["width"] ?? 0)x\($0["height"] ?? 0)" }.joined(separator: ",") ?? "nil", privacy: .public)"
                )
            }
        }

        let publishedTimeText: String? = {
            for row in metaRows.dropFirst() {
                guard let parts = row["metadataParts"] as? [[String: Any]] else { continue }
                for part in parts {
                    guard let text = part["text"] as? [String: Any],
                        let str = text["content"] as? String ?? extractText(text)
                    else { continue }
                    if parseRelativeDate(str) != nil { return spellingOutRelativeDate(str) }
                }
            }
            return nil
        }()

        return Video(
            id: videoId, title: title, channelTitle: channelTitle, channelId: channelId,
            thumbnailURL: thumbURL, duration: (thumbVM?["overlays"]).flatMap { lockupBadgeDuration(in: $0) },
            viewCount: {
                // BUG-011 fix: extract viewCount from contentMetadataViewModel metadataRows.
                // Row index 1 (second row) often contains "N views" or compact count.
                for row in metaRows.dropFirst() {
                    guard let parts = row["metadataParts"] as? [[String: Any]] else { continue }
                    for part in parts {
                        guard let text = part["text"] as? [String: Any],
                            let str = text["content"] as? String ?? extractText(text)
                        else { continue }
                        if let count = extractViewCount(str) { return count }
                    }
                }
                return nil
            }(),
            publishedAt: publishedTimeText.flatMap { parseRelativeDate($0) },
            publishedTimeText: publishedTimeText,
            isLive: (thumbVM?["overlays"]).map { lockupBadgeIsLive(in: $0) } ?? false, isShort: isShort, badges: []
        )
    }

    /// Whether a (non-Shorts) lockup is a video. `contentType` says so when present; without
    /// it, a watchEndpoint into a playlist with a collection thumbnail (no plain video
    /// thumbnail) is a playlist or Mix.
    static func isVideoLockup(_ lockup: [String: Any], watchEndpoint: [String: Any]?, hasVideoThumbnail: Bool) -> Bool {
        if let contentType = lockup["contentType"] as? String {
            return contentType == "LOCKUP_CONTENT_TYPE_VIDEO"
        }
        return watchEndpoint?["playlistId"] == nil || hasVideoThumbnail
    }

    /// The first `thumbnailBadgeViewModel.text` under a lockup's thumbnail overlays that parses
    /// as a duration ("12:34", "1:02:03").
    nonisolated func lockupBadgeDuration(in obj: Any) -> TimeInterval? {
        lockupThumbnailBadges(in: obj).lazy.compactMap { badge in
            (badge["text"] as? String).flatMap { self.parseDuration($0.trimmingCharacters(in: .whitespaces)) }
        }.first
    }

    /// `true` when a lockup's thumbnail overlays carry the LIVE badge.
    nonisolated func lockupBadgeIsLive(in obj: Any) -> Bool {
        lockupThumbnailBadges(in: obj).contains {
            ($0["badgeStyle"] as? String) == "THUMBNAIL_OVERLAY_BADGE_STYLE_LIVE"
                || ($0["text"] as? String)?.trimmingCharacters(in: .whitespaces).uppercased() == "LIVE"
        }
    }

    /// Every `thumbnailBadgeViewModel` under a lockup's thumbnail overlays, in order.
    nonisolated private func lockupThumbnailBadges(in obj: Any, depth: Int = 0) -> [[String: Any]] {
        guard depth < 8 else { return [] }
        if let dict = obj as? [String: Any] {
            if let badge = dict["thumbnailBadgeViewModel"] as? [String: Any] { return [badge] }
            return dict.values.flatMap { lockupThumbnailBadges(in: $0, depth: depth + 1) }
        }
        if let array = obj as? [Any] {
            return array.flatMap { lockupThumbnailBadges(in: $0, depth: depth + 1) }
        }
        return []
    }
}
