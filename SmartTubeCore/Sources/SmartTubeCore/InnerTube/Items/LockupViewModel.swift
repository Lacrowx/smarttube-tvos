import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

/// A WEB `lockupViewModel`: a video on Home, a channel page, a playlist or below a video. (Android: LockupItem.)
struct LockupViewModel {
    private let watchEndpoint: JSONNode
    private let reelEndpoint: JSONNode
    private let metadata: JSONNode
    private let thumbnail: JSONNode
    private let rows: [JSONNode]

    private init(_ lockup: JSONNode) {
        let command = lockup["rendererContext", "commandContext", "onTap", "innertubeCommand"]
        watchEndpoint = command["watchEndpoint"]
        reelEndpoint = command["reelWatchEndpoint"]
        metadata = lockup["metadata", "lockupMetadataViewModel"]
        thumbnail = lockup["contentImage", "thumbnailViewModel"]
        rows = metadata["metadata", "contentMetadataViewModel", "metadataRows"].list
    }

    static func video(in lockup: JSONNode) throws(DroppedItem) -> Video {
        let item = LockupViewModel(lockup)
        guard let id = item.reelEndpoint["videoId"].string ?? item.watchEndpoint["videoId"].string
        else { throw .noVideoID }
        // Playlists and Mixes are lockups too: their watchEndpoint opens the first video of the list.
        guard item.isShort || item.isVideo(contentType: lockup["contentType"].string) else {
            throw DroppedItem(lockup["contentType"].string ?? "a playlist")
        }
        return item.video(id: id)
    }

    /// `contentType` says so when present; without it, a watchEndpoint into a playlist with a
    /// collection thumbnail (no plain video thumbnail) is a playlist or Mix.
    private func isVideo(contentType: String?) -> Bool {
        if let contentType { return contentType == "LOCKUP_CONTENT_TYPE_VIDEO" }
        return !watchEndpoint["playlistId"].exists || thumbnail.object != nil
    }

    /// Only the endpoint counts here. #41 suspects Shorts that arrive as plain videos; a portrait
    /// thumbnail would show one, so that is logged.
    private var isShort: Bool { reelEndpoint.object != nil }

    private func video(id: String) -> Video {
        // The first row names the channel, except on a channel's own Videos tab: there it is the counts.
        let firstRow = rows.first.map(Self.texts) ?? []
        let namesChannel = !firstRow.contains(where: Self.isCountsText)
        let counts = rows.dropFirst(namesChannel ? 1 : 0).flatMap(Self.texts)
        let age = counts.first { YouTubeText.relativeDate($0) != nil }.map(YouTubeText.spellingOutRelativeDate)
        let start = counts.lazy.compactMap(YouTubeText.scheduledDate).first
        let badges = badges
        let images = thumbnail["image"].viewModelImages
        if !isShort, images.hasPortraitImage {
            tubeLog.debug("lockup \(id, privacy: .public) is no Short but has a portrait thumbnail (#41)")
        }
        return Video(
            id: id,
            title: metadata["title"].content ?? "",
            channelTitle: namesChannel ? firstRow.first ?? "" : "",
            channelId: channelId,
            thumbnailURL: images.lastImageURL,
            // "LIVE" and the like are no duration.
            duration: badges.lazy.compactMap { $0.text.flatMap(YouTubeText.duration) }.first,
            viewCount: counts.lazy.compactMap(YouTubeText.viewCount).first,
            publishedAt: start ?? age.flatMap(YouTubeText.relativeDate),
            publishedTimeText: age,
            isLive: badges.contains(where: \.isLive),
            isUpcoming: start != nil,
            isShort: isShort
        )
    }

    /// In the endpoint, behind a name in the metadata, or behind the channel's avatar (related videos).
    private var channelId: String? {
        watchEndpoint["channelId"].string ?? reelEndpoint["channelId"].string
            ?? rows.lazy.flatMap { $0["metadataParts"].list }.flatMap { $0["text", "commandRuns"].list }
            .compactMap { $0["onTap", "innertubeCommand"].channelId }.first
            ?? metadata[
                "image", "decoratedAvatarViewModel", "rendererContext", "commandContext", "onTap", "innertubeCommand"
            ].channelId
    }

    private static func texts(ofRow row: JSONNode) -> [String] {
        row["metadataParts"].list.compactMap { $0["text"].content }
    }

    /// Whether a text in the metadata is "365K views", "1 month ago" or, before it starts,
    /// "Scheduled for 12/18/26, 10:00 PM", and not a channel name.
    private static func isCountsText(_ text: String) -> Bool {
        let pattern =
            #"(?i)^((\d[\d.,]*\s?[KMB]?|No) (views?|watching|waiting)|(Streamed |Premiered )?\d+ ?[a-z]+ ago|(Scheduled for|Premieres) \d.*)$"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    // MARK: - The thumbnail's badges

    private struct Badge {
        let text: String?
        let isLive: Bool
    }

    /// In `thumbnailOverlayBadgeViewModel.thumbnailBadges[]` or (newer)
    /// `thumbnailBottomOverlayViewModel.badges[]`.
    private var badges: [Badge] {
        var badges: [Badge] = []
        thumbnail["overlays"].forEachObject { object in
            let badge = object["thumbnailBadgeViewModel"]
            guard badge.object != nil else { return true }
            let text = badge["text"].string?.trimmingCharacters(in: .whitespaces)
            let isLive =
                badge["badgeStyle"].string == "THUMBNAIL_OVERLAY_BADGE_STYLE_LIVE" || text?.uppercased() == "LIVE"
            badges.append(Badge(text: text, isLive: isLive))
            return false
        }
        return badges
    }
}
