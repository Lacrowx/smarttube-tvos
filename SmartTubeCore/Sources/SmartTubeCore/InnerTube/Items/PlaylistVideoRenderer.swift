import Foundation

/// A WEB `playlistVideoRenderer`: an entry of a playlist. It names its channel and views in
/// `shortBylineText` and `shortViewCountText`, where a `videoRenderer` has `ownerText` and `viewCountText`.
enum PlaylistVideoRenderer {
    static func video(in entry: JSONNode) throws(DroppedItem) -> Video {
        guard let id = entry["videoId"].string else { throw .noVideoID }
        let overlays = ThumbnailOverlays(entry["thumbnailOverlays"])
        guard !overlays.hasMembershipBadge, !MetadataBadges(entry["badges"]).isMembersOnly else {
            throw .membersOnly
        }
        let byline = entry["shortBylineText"].exists ? entry["shortBylineText"] : entry["ownerText"]
        let duration = entry["lengthText"].text.flatMap(YouTubeText.duration)
        let views = entry["shortViewCountText"].text ?? entry["viewCountText"].text
        let age = entry["publishedTimeText"].text
        return Video(
            id: id,
            title: entry["title"].text ?? "",
            channelTitle: entry["shortBylineText"].text ?? entry["ownerText"].text ?? "",
            channelId: byline.bylineChannelId,
            thumbnailURL: entry["thumbnail", "thumbnails"].lastImageURL,
            duration: duration,
            viewCount: views.flatMap(YouTubeText.number) ?? entry["viewCount"].int,
            publishedAt: age.flatMap(YouTubeText.relativeDate),
            publishedTimeText: age,
            isShort: VideoRenderer.isShort(entry, duration: duration),
            watchProgress: overlays.watchProgress,
            // Removing this entry needs its own token (#122).
            setVideoId: entry["setVideoId"].string
        )
    }
}
