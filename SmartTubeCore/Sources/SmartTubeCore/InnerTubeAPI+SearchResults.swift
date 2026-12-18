import Foundation

extension InnerTubeAPI {
    /// A WEB search page: its videos, and the channels and playlists among them.
    nonisolated func parseSearchResults(from json: [String: Any], title: String) throws -> VideoGroup {
        var group = try parseVideoGroup(from: json, title: title)
        walkSearchItems(json) { key, item in
            switch key {
            case "channelRenderer":
                if let channel = parseSearchChannel(item) { group.channels.append(channel) }
            case "lockupViewModel":
                if let playlist = parseSearchPlaylist(item) { group.playlists.append(playlist) }
            default:
                break
            }
        }
        return group
    }

    nonisolated private func walkSearchItems(_ obj: Any, depth: Int = 0, _ visit: (String, [String: Any]) -> Void) {
        guard depth < 30 else { return }
        if let dict = obj as? [String: Any] {
            for (key, value) in dict {
                if key == "channelRenderer" || key == "lockupViewModel", let item = value as? [String: Any] {
                    visit(key, item)
                } else {
                    walkSearchItems(value, depth: depth + 1, visit)
                }
            }
        } else if let array = obj as? [Any] {
            for value in array { walkSearchItems(value, depth: depth + 1, visit) }
        }
    }

    /// WEB puts the @handle in `subscriberCountText` and the subscriber count in `videoCountText`.
    nonisolated private func parseSearchChannel(_ renderer: [String: Any]) -> Channel? {
        guard let id = renderer["channelId"] as? String, !id.isEmpty,
            let title = (renderer["title"] as? [String: Any]).flatMap({ extractText($0) })
        else { return nil }
        let thumbnail =
            ((renderer["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]])?
            .last?["url"] as? String
        let subscribers = [renderer["videoCountText"], renderer["subscriberCountText"]]
            .compactMap { ($0 as? [String: Any]).flatMap { extractText($0) } }
            .first { $0.lowercased().contains("subscriber") }
        return Channel(
            id: id, title: title,
            thumbnailURL: thumbnail.flatMap { URL(string: $0.hasPrefix("//") ? "https:\($0)" : $0) },
            subscriberCount: subscribers)
    }

    /// Mixes (RD…) are playlist lockups too, but browsing one answers with an alert and no videos.
    nonisolated private func parseSearchPlaylist(_ lockup: [String: Any]) -> PlaylistInfo? {
        guard lockup["contentType"] as? String == "LOCKUP_CONTENT_TYPE_PLAYLIST",
            let id = lockup["contentId"] as? String, !id.isEmpty, !id.hasPrefix("RD"),
            let title = ((lockup["metadata"] as? [String: Any])?["lockupMetadataViewModel"] as? [String: Any])
                .flatMap({ $0["title"] as? [String: Any] })
                .flatMap({ $0["content"] as? String ?? extractText($0) })
        else { return nil }
        let thumbnailVM =
            (((lockup["contentImage"] as? [String: Any])?["collectionThumbnailViewModel"] as? [String: Any])?[
                "primaryThumbnail"] as? [String: Any])?["thumbnailViewModel"] as? [String: Any]
        let image = thumbnailVM?["image"] as? [String: Any]
        let thumbnail = ((image?["sources"] ?? image?["thumbnails"]) as? [[String: Any]])?.last?["url"] as? String
        let videoCount = (thumbnailVM?["overlays"] as? [[String: Any]])?
            .compactMap {
                ($0["thumbnailOverlayBadgeViewModel"] as? [String: Any])?["thumbnailBadges"] as? [[String: Any]]
            }
            .joined()
            .compactMap { ($0["thumbnailBadgeViewModel"] as? [String: Any])?["text"] as? String }
            .compactMap { extractNumber($0) }
            .first
        return PlaylistInfo(id: id, title: title, videoCount: videoCount, thumbnailURL: thumbnail.flatMap(URL.init))
    }
}
