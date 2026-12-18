import Foundation

/// A `reelItemRenderer`: a Short.
enum ReelItemRenderer {
    static func video(in reel: JSONNode) throws(DroppedItem) -> Video {
        guard let id = reel["videoId"].string else { throw .noVideoID }
        let byline = reel["ownerText"].object != nil ? reel["ownerText"] : reel["shortBylineText"]
        // A video by several channels names them all ("Inequality Media and Robert Reich"); the
        // card shows the first with a link, its uploader (#118).
        let uploader = byline["runs"].list.first { $0["navigationEndpoint"].exists }
        return Video(
            id: id,
            title: reel["headline"].text ?? "",
            channelTitle: uploader?["text"].string ?? byline.text ?? "",
            channelId: reel["navigationEndpoint", "reelWatchEndpoint", "channelId"].string
                ?? byline.bylineChannelId,
            thumbnailURL: reel["thumbnail", "thumbnails"].lastImageURL,
            viewCount: reel["viewCountText"].text.flatMap(YouTubeText.number),
            isShort: true,
            hasPortraitThumbnail: true
        )
    }
}
