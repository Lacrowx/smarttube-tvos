import Foundation

// MARK: - FeedFilter
//
// Which videos a feed leaves out, from Settings › Home & Feeds. Every feed filters through this
// one predicate; `init(_:for:)` says, in one place, which settings apply to which feed.

public struct FeedFilter: Equatable, Sendable {
    /// The feeds and the settings each one follows.
    public enum Feed: Sendable {
        /// Search results, Home and Live: every setting.
        case search, home, live
        /// Library › Subscriptions: every setting but Hide AI Channels. The viewer chose these channels.
        case subscriptions
        /// The player's Related videos, which autoplay picks from: every setting.
        case related
        /// Library › History: what was watched, as it was; nothing is left out.
        case history
        /// Library › Playlists, a playlist's videos and a channel's Videos tab: Hide Shorts and
        /// Hide Live Shorts. (A channel's own page shows its videos even when the channel is blocked.)
        case playlists, playlist, channelVideos
    }

    public var hidesShorts = false
    public var hidesLiveShorts = false
    public var hidesPremieres = false
    public var blockedChannelIDs: Set<String> = []
    /// `AIChannelStore.matches`.
    public var aiChannels: Set<String> = []

    public init(
        hidesShorts: Bool = false, hidesLiveShorts: Bool = false, hidesPremieres: Bool = false,
        blockedChannelIDs: Set<String> = [], aiChannels: Set<String> = []
    ) {
        self.hidesShorts = hidesShorts
        self.hidesLiveShorts = hidesLiveShorts
        self.hidesPremieres = hidesPremieres
        self.blockedChannelIDs = blockedChannelIDs
        self.aiChannels = aiChannels
    }

    public init(_ settings: AppSettings, for feed: Feed, aiChannels: Set<String> = []) {
        switch feed {
        case .search, .subscriptions, .home, .live, .related:
            self.init(
                hidesShorts: settings.hideShorts, hidesLiveShorts: settings.hideLiveShorts,
                hidesPremieres: settings.hideVideoPremieres, blockedChannelIDs: settings.blockedChannelMatches,
                aiChannels: feed == .subscriptions ? [] : aiChannels)
        case .history:
            self.init()
        case .playlists, .playlist, .channelVideos:
            self.init(hidesShorts: settings.hideShorts, hidesLiveShorts: settings.hideLiveShorts)
        }
    }

    /// Whether the feed shows `video`.
    public func allows(_ video: Video) -> Bool {
        if hidesShorts, video.isShort { return false }
        if hidesLiveShorts, video.isLive, video.isShort { return false }
        if hidesPremieres, video.isUpcoming { return false }
        return !video.isFromChannel(in: blockedChannelIDs) && !video.isFromChannel(in: aiChannels)
    }

    /// For what the viewer chose or watched: a list of others doesn't hide it.
    var forOwnChoice: FeedFilter {
        var filter = self
        filter.aiChannels = []
        return filter
    }

    /// `videos` as the feed shows them, in their order.
    public func apply(_ videos: [Video]) -> [Video] {
        self == FeedFilter() ? videos : videos.filter(allows)
    }
}
