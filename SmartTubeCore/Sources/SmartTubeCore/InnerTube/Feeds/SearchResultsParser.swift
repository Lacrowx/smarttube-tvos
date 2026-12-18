import Foundation

extension InnerTubeAPI {
    /// A WEB search page: its videos, and the channels and playlists among them.
    nonisolated func parseSearchResults(from json: [String: Any], title: String) throws -> VideoGroup {
        var group = try parseVideoGroup(from: json, title: title)
        JSONNode(json).forEachObject { object in
            let (channel, lockup) = (object["channelRenderer"], object["lockupViewModel"])
            if let channel = SearchResult.channel(channel) { group.channels.append(channel) }
            if let playlist = SearchResult.playlist(lockup) { group.playlists.append(playlist) }
            return channel.object == nil && lockup.object == nil
        }
        return group
    }
}

private enum SearchResult {
    /// WEB puts the @handle in `subscriberCountText` and the subscriber count in `videoCountText`.
    static func channel(_ renderer: JSONNode) -> Channel? {
        guard let id = renderer["channelId"].string, !id.isEmpty, let title = renderer["title"].text
        else { return nil }
        return Channel(
            id: id, title: title,
            thumbnailURL: renderer["thumbnail", "thumbnails"].list.last?["url"].httpsURL,
            subscriberCount: [renderer["videoCountText"], renderer["subscriberCountText"]]
                .compactMap(\.text).first { $0.lowercased().contains("subscriber") })
    }

    /// Mixes (RD…) are playlist lockups too, but browsing one answers with an alert and no videos.
    static func playlist(_ lockup: JSONNode) -> PlaylistInfo? {
        guard lockup["contentType"].string == "LOCKUP_CONTENT_TYPE_PLAYLIST",
            let id = lockup["contentId"].string, !id.isEmpty, !id.hasPrefix("RD"),
            let title = lockup["metadata", "lockupMetadataViewModel", "title"].content
        else { return nil }
        let thumbnail = lockup[
            "contentImage", "collectionThumbnailViewModel", "primaryThumbnail", "thumbnailViewModel"]
        let image = thumbnail["image"]
        let badges = thumbnail["overlays"].list.flatMap {
            $0["thumbnailOverlayBadgeViewModel", "thumbnailBadges"].list
        }
        return PlaylistInfo(
            id: id, title: title,
            videoCount: badges.lazy.compactMap { $0["thumbnailBadgeViewModel", "text"].string }
                .compactMap(YouTubeText.number).first,
            thumbnailURL: (image["sources"].exists ? image["sources"] : image["thumbnails"]).lastImageURL)
    }
}
