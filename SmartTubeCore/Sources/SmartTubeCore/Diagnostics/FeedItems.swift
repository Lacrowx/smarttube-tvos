/// The kind of item a feed answer is made of. Counting them tells an empty feed from one the
/// parser no longer understands, whatever YouTube now wraps its items in.
enum FeedItems: Sendable {
    case videos, playlists, channels

    /// Parts of an answer that link to an item the feed doesn't list: a channel page's trailer and
    /// community posts, a playlist's own picture, the signed-in account's channel, and below a video its
    /// description, chapters, info cards and WEB's end screen.
    static let besideTheFeed: Set<String> = [
        "channelVideoPlayerRenderer", "guideAccountEntryRenderer", "videoSecondaryInfoRenderer",
        "endScreenVideoRenderer", "playlistSidebarPrimaryInfoRenderer", "macroMarkersListItemRenderer",
        "compactInfocardRenderer", "structuredDescriptionContentRenderer", "postRenderer",
    ]

    /// Ads and promotions.
    static let adRenderers: Set<String> = [
        "adSlotRenderer", "adRenderer", "promotedSparklesVideoRenderer", "promotedVideoRenderer",
        "adBreakServiceRenderer", "movingThumbnailRenderer",
    ]

    /// The distinct items `json` links to.
    func count(in json: [String: Any]) -> Int {
        var ids = Set<String>()
        collect(from: json, into: &ids, depth: 0)
        return ids.count
    }

    private func collect(from value: Any, into ids: inout Set<String>, depth: Int) {
        guard depth < 60 else { return }
        if let dictionary = value as? [String: Any] {
            for (key, value) in dictionary where !Self.besideTheFeed.contains(key) {
                if let string = value as? String {
                    if let id = itemID(key: key, value: string) { ids.insert(id) }
                } else {
                    collect(from: value, into: &ids, depth: depth + 1)
                }
            }
        } else if let array = value as? [Any] {
            for value in array { collect(from: value, into: &ids, depth: depth + 1) }
        }
    }

    private func itemID(key: String, value: String) -> String? {
        switch (self, key) {
        case (.videos, "videoId"): value
        case (.playlists, "playlistId"): value
        case (.playlists, "browseId") where value.hasPrefix("VL"): String(value.dropFirst(2))
        case (.channels, "browseId") where value.hasPrefix("UC"): value
        default: nil
        }
    }
}
