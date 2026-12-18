import Foundation

/// A WEB `shortsLockupViewModel`: a Short in a shelf of search results. It has no length and no channel.
enum ShortsLockupViewModel {
    static func video(in short: JSONNode) throws(DroppedItem) -> Video {
        let endpoint = short["onTap", "innertubeCommand", "reelWatchEndpoint"]
        guard let id = endpoint["videoId"].string, !id.isEmpty else { throw .noVideoID }
        let metadata = short["overlayMetadata"]
        let images = endpoint["thumbnail", "thumbnails"]
        let image =
            images.list.last?["url"].string == nil
            ? short["thumbnailViewModel", "image", "sources"] : images
        return Video(
            id: id,
            title: metadata["primaryText", "content"].string ?? "",
            channelTitle: "",
            thumbnailURL: image.lastImageURL,
            viewCount: metadata["secondaryText", "content"].string.flatMap(YouTubeText.number),
            isShort: true
        )
    }
}
