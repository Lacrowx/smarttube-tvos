import Foundation

/// A WEB `videoRenderer`, or one of its variants: `gridVideoRenderer` has its length and channel
/// in other places, `compactVideoRenderer` is the older related video.
enum VideoRenderer {
    static func video(in video: JSONNode) throws(DroppedItem) -> Video {
        guard let id = video["videoId"].string else { throw .noVideoID }
        let overlays = ThumbnailOverlays(video["thumbnailOverlays"])
        let badges = MetadataBadges(video["badges"])
        let byline = video["ownerText"].exists ? video["ownerText"] : video["shortBylineText"]
        let duration = (video["lengthText"].text ?? overlays.lengthText).flatMap(YouTubeText.duration)
        // Some answers leave out viewCountText; a few compact ones have a plain number.
        let views = video["viewCountText"].text ?? video["shortViewCountText"].text
        let age = video["publishedTimeText"].text
        let start = video["upcomingEventData", "startTime"].string.flatMap(TimeInterval.init)
            .map(Date.init(timeIntervalSince1970:))
        let tokens = feedbackTokens(in: video)
        return Video(
            id: id,
            title: video["title"].text ?? video["headline"].text ?? "",
            channelTitle: video["ownerText"].text ?? video["shortBylineText"].text ?? "",
            channelId: byline.bylineChannelId,
            thumbnailURL: video["thumbnail", "thumbnails"].lastImageURL,
            duration: duration,
            viewCount: views.flatMap(YouTubeText.number) ?? video["viewCount"].int,
            publishedAt: start ?? age.flatMap(YouTubeText.relativeDate),
            publishedTimeText: age,
            isLive: badges.isLive || overlays.hasStyle("LIVE"),
            isUpcoming: start != nil || overlays.hasStyle("UPCOMING"),
            isShort: isShort(video, duration: duration),
            watchProgress: overlays.watchProgress,
            badges: badges.labels,
            notInterestedToken: tokens["NOT_INTERESTED"],
            dontLikeToken: tokens["DISLIKE"],
            hideChannelToken: tokens["BLOCK_CHANNEL"]
        )
    }

    /// The tokens of the menu's feedback items by icon. They share one endpoint (`/feedback`).
    private static func feedbackTokens(in video: JSONNode) -> [String: String] {
        var tokens: [String: String] = [:]
        for item in video["menu", "menuRenderer", "items"].list.map({ $0["menuServiceItemRenderer"] }) {
            if let icon = item["icon", "iconType"].string,
                let token = item["serviceEndpoint", "feedbackEndpoint", "feedbackToken"].string
            {
                tokens[icon] = token
            }
        }
        return tokens
    }

    /// Whether a `videoRenderer` or `playlistVideoRenderer` is a Short. Only videos that fit
    /// `ShortsLength` (or of unknown length) can be: YouTube sometimes attaches Shorts signals to
    /// regular videos (also published as a Short, shown near Shorts, or with a portrait thumbnail
    /// such as a trailer). Any one signal is enough; the subscriptions feed often has only the overlay.
    static func isShort(_ video: JSONNode, duration: TimeInterval?) -> Bool {
        ShortsLength.fits(duration, unknown: true)
            && (video["navigationEndpoint", "reelWatchEndpoint"].exists
                || ThumbnailOverlays(video["thumbnailOverlays"]).hasStyle("SHORTS")
                || isShortsStream(video["navigationEndpoint", "watchEndpoint"])
                || video["thumbnail", "thumbnails"].hasPortraitImage)
    }
}
