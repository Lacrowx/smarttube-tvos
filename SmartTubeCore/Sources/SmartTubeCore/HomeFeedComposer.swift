import Foundation

// MARK: - Home feed (tvOS Home screen)
//
// The tvOS Home screen shows a few featured videos and a fixed list of rows. `HomeFeedComposer`
// builds both from the raw feeds in one pure function, so every rule (dedup, the featured mix)
// lives in one place and is unit-tested.

/// The rows of the tvOS Home screen, in display order.
public enum HomeRowKind: String, CaseIterable, Codable, Sendable {
    case continueWatching
    case subscriptions
    case shorts
    case playlists
    /// Last: an endless grid that loads more as it scrolls.
    case recommended

    /// The rows with a switch in Settings › Home Rows. Not Shorts: Hide Shorts turns them off
    /// everywhere, and a second switch for the row alone left people looking for the other one.
    public static let switchable = allCases.filter { $0 != .shorts }

    /// Shown in Settings › Home rows.
    public var settingsTitle: String {
        switch self {
        case .continueWatching: return "Continue Watching"
        case .subscriptions: return "New from Subscriptions"
        case .recommended: return "Recommended for You"
        case .shorts: return "Shorts"
        case .playlists: return "Playlists"
        }
    }

    /// Rows that need a signed-in account.
    var isPersonal: Bool {
        switch self {
        case .continueWatching, .subscriptions, .playlists: return true
        case .recommended, .shorts: return false
        }
    }
}

public struct FeaturedVideo: Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case subscription
        case recommended
    }

    public let video: Video
    public let source: Source

    public init(video: Video, source: Source) {
        self.video = video
        self.source = source
    }
}

public struct HomeRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: HomeRowKind
    public let title: String
    public var videos: [Video]
    public var playlists: [PlaylistInfo]

    public init(
        id: String, kind: HomeRowKind, title: String, videos: [Video] = [], playlists: [PlaylistInfo] = []
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.videos = videos
        self.playlists = playlists
    }
}

public struct HomeFeed: Sendable {
    public var featured: [FeaturedVideo]
    public var rows: [HomeRow]

    public init(featured: [FeaturedVideo] = [], rows: [HomeRow] = []) {
        self.featured = featured
        self.rows = rows
    }
}

public struct HomeFeedInput: Sendable {
    public var subscriptions: [Video]
    public var recommendations: [Video]
    /// The ones among `recommendations` that come from the watch history, not from YouTube's
    /// feed. They load later, so they aren't featured: the featured videos would change.
    public var historyPickIDs: Set<String>
    public var history: [Video]
    public var shorts: [Video]
    public var playlists: [PlaylistInfo]
    public var isSignedIn: Bool
    /// Off: the videos that would be featured stay in their rows.
    public var showFeatured: Bool
    public var enabledRows: Set<HomeRowKind>
    /// Filters Recommended for You. Not the featured videos, which shouldn't change as more
    /// recommendations load.
    public var recommendedAge: RecommendedAge
    /// Channels whose videos Home leaves out everywhere (`AppSettings.blockedChannels`).
    public var blockedChannelIDs: Set<String>

    public init(
        subscriptions: [Video] = [],
        recommendations: [Video] = [],
        historyPickIDs: Set<String> = [],
        history: [Video] = [],
        shorts: [Video] = [],
        playlists: [PlaylistInfo] = [],
        isSignedIn: Bool,
        showFeatured: Bool = true,
        enabledRows: Set<HomeRowKind> = Set(HomeRowKind.allCases),
        recommendedAge: RecommendedAge = .anyTime,
        blockedChannelIDs: Set<String> = []
    ) {
        self.subscriptions = subscriptions
        self.recommendations = recommendations
        self.historyPickIDs = historyPickIDs
        self.history = history
        self.shorts = shorts
        self.playlists = playlists
        self.isSignedIn = isSignedIn
        self.showFeatured = showFeatured
        self.enabledRows = enabledRows
        self.recommendedAge = recommendedAge
        self.blockedChannelIDs = blockedChannelIDs
    }
}

public enum HomeFeedComposer {
    /// How many featured videos, and the subscription/recommendation pattern they follow.
    static let featuredPattern: [FeaturedVideo.Source] = [
        .subscription, .recommended, .subscription, .recommended, .subscription,
    ]
    /// Continue Watching: started but not finished.
    static let continueWatchingRange: ClosedRange<Double> = 0.05...0.95
    /// This much of a long video counts as started even under 5 % (5 % of a 3-hour video is
    /// 9 minutes).
    static let continueWatchingMinimumTime: TimeInterval = 60

    /// Started and not finished: 5–95 % watched, or at least `continueWatchingMinimumTime` of
    /// a long video.
    static func isInProgress(_ video: Video) -> Bool {
        guard let progress = video.watchProgress, progress <= continueWatchingRange.upperBound else { return false }
        if progress >= continueWatchingRange.lowerBound { return true }
        guard let duration = video.duration, duration > 0 else { return false }
        return progress * duration >= continueWatchingMinimumTime
    }
    public static let watchLaterPlaylistID = "WL"

    public static func compose(_ input: HomeFeedInput) -> HomeFeed {
        var input = input
        let blocked = input.blockedChannelIDs
        input.subscriptions = input.subscriptions.excludingChannels(blocked)
        input.recommendations = input.recommendations.excludingChannels(blocked)
        input.history = input.history.excludingChannels(blocked)
        input.shorts = input.shorts.excludingChannels(blocked)
        var seen = Set<String>()
        /// The videos not shown yet.
        func take(_ videos: [Video]) -> [Video] { videos.filter { seen.insert($0.id).inserted } }

        let signedIn = input.isSignedIn
        // Newest first, like Library › Subscriptions: YouTube's TV feed mixes ages
        // ("4 hours ago, 3 days ago, 1 day ago"). Undated videos keep their place at the end.
        let subscriptionVideos =
            signedIn
            ? input.subscriptions.filter { !$0.isShort }.enumerated()
                .sorted { a, b in
                    let (da, db) = (a.element.publishedAt ?? .distantPast, b.element.publishedAt ?? .distantPast)
                    return da != db ? da > db : a.offset < b.offset
                }
                .map(\.element)
            : []
        // Like YouTube's home: subscribed channels too (Subscriptions has the newest uploads;
        // `take` keeps a video in one row only). Finished videos aren't recommended again.
        let recommendedVideos = input.recommendations.filter { !$0.isShort && !$0.isFinishedRemotely }

        // Featured: new (unstarted) uploads and recommendations, interleaved; one source fills
        // the other's slots when it runs short.
        var newUploads = subscriptionVideos.filter {
            ($0.watchProgress ?? 0) < continueWatchingRange.lowerBound && !isInProgress($0)
        }[...]
        var picks = recommendedVideos.filter { !input.historyPickIDs.contains($0.id) }[...]
        var featured: [FeaturedVideo] = []
        for wanted in input.showFeatured ? featuredPattern : [] {
            let order: [FeaturedVideo.Source] =
                wanted == .subscription ? [.subscription, .recommended] : [.recommended, .subscription]
            for source in order {
                let candidate =
                    source == .subscription
                    ? popUnseen(&newUploads, seen: seen) : popUnseen(&picks, seen: seen)
                if let candidate {
                    seen.insert(candidate.id)
                    featured.append(FeaturedVideo(video: candidate, source: source))
                    break
                }
            }
        }

        var rows: [HomeRow] = []
        func add(_ kind: HomeRowKind, title: String, videos: [Video], evenIfEmpty: Bool = false) {
            guard input.enabledRows.contains(kind), signedIn || !kind.isPersonal else { return }
            let kept = take(videos)
            guard evenIfEmpty || !kept.isEmpty else { return }
            rows.append(HomeRow(id: kind.rawValue, kind: kind, title: title, videos: kept))
        }

        add(
            .continueWatching, title: HomeRowKind.continueWatching.settingsTitle,
            videos: input.history.filter {
                !$0.isShort && isInProgress($0)
            })
        add(.subscriptions, title: HomeRowKind.subscriptions.settingsTitle, videos: subscriptionVideos)
        add(
            .shorts, title: HomeRowKind.shorts.settingsTitle,
            videos: input.shorts + input.subscriptions.filter(\.isShort))

        if input.enabledRows.contains(.playlists), signedIn, !input.playlists.isEmpty {
            let playlists =
                input.playlists.filter { $0.id == watchLaterPlaylistID }
                + input.playlists.filter { $0.id != watchLaterPlaylistID }
            rows.append(
                HomeRow(
                    id: HomeRowKind.playlists.rawValue, kind: .playlists,
                    title: HomeRowKind.playlists.settingsTitle, playlists: playlists))
        }

        // The row's header has the age filter's button, so filtering everything out keeps the row.
        add(
            .recommended, title: HomeRowKind.recommended.settingsTitle,
            videos: recommendedVideos.filter(input.recommendedAge.includes),
            evenIfEmpty: input.recommendedAge != .anyTime && !recommendedVideos.isEmpty)

        return HomeFeed(featured: featured, rows: rows)
    }

    /// The lists' videos taking turns (the first of each, then the second of each, …), each
    /// video once.
    static func interleaved(_ lists: [[Video]]) -> [Video] {
        var seen = Set<String>()
        var queues = lists.map { $0[...] }
        var result: [Video] = []
        while queues.contains(where: { !$0.isEmpty }) {
            for index in queues.indices {
                guard let video = popUnseen(&queues[index], seen: seen) else { continue }
                seen.insert(video.id)
                result.append(video)
            }
        }
        return result
    }

    private static func popUnseen(_ queue: inout ArraySlice<Video>, seen: Set<String>) -> Video? {
        while let candidate = queue.popFirst() {
            if !seen.contains(candidate.id) { return candidate }
        }
        return nil
    }
}
