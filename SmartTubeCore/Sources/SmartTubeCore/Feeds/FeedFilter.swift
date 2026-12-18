import Foundation

// MARK: - FeedFilter
//
// Which videos a feed leaves out, from Settings › Home & Feeds. Every feed filters through this
// one predicate; `init(_:for:)` says, in one place, which settings apply to which feed.

public struct FeedFilter: Equatable, Sendable {
    /// The feeds and the settings each one follows.
    public enum Feed: Sendable {
        /// Search results: every setting.
        case search
        /// Library › Subscriptions: Hide Shorts and blocked channels.
        case subscriptions
        /// Library › History: what was watched, as it was; nothing is left out.
        case history
        /// Library › Playlists, a playlist's videos and a channel's Videos tab: Hide Shorts.
        /// (A channel's own page shows its videos even when the channel is blocked.)
        case playlists, playlist, channelVideos
        /// Home: Hide Shorts and blocked channels (the Home view model applies them per row).
        case home
        /// The player's Related videos, which autoplay picks from: as Home.
        case related
    }

    public var hidesShorts = false
    public var hidesLiveShorts = false
    public var hidesPremieres = false
    public var blockedChannelIDs: Set<String> = []

    public init(
        hidesShorts: Bool = false, hidesLiveShorts: Bool = false, hidesPremieres: Bool = false,
        blockedChannelIDs: Set<String> = []
    ) {
        self.hidesShorts = hidesShorts
        self.hidesLiveShorts = hidesLiveShorts
        self.hidesPremieres = hidesPremieres
        self.blockedChannelIDs = blockedChannelIDs
    }

    public init(_ settings: AppSettings, for feed: Feed) {
        let blocked = settings.blockedChannelMatches
        switch feed {
        case .search:
            self.init(
                hidesShorts: settings.hideShorts, hidesLiveShorts: settings.hideLiveShorts,
                hidesPremieres: settings.hideVideoPremieres, blockedChannelIDs: blocked)
        case .subscriptions, .home, .related:
            self.init(hidesShorts: settings.hideShorts, blockedChannelIDs: blocked)
        case .history:
            self.init()
        case .playlists, .playlist, .channelVideos:
            self.init(hidesShorts: settings.hideShorts)
        }
    }

    /// Whether the feed shows `video`. A video without a channel ID is never blocked.
    public func allows(_ video: Video) -> Bool {
        if hidesShorts, video.isShort { return false }
        if hidesLiveShorts, video.isLive, video.isShort { return false }
        if hidesPremieres, video.isUpcoming { return false }
        return !video.isFromChannel(in: blockedChannelIDs)
    }

    /// `videos` as the feed shows them, in their order.
    public func apply(_ videos: [Video]) -> [Video] {
        self == FeedFilter() ? videos : videos.filter(allows)
    }
}
