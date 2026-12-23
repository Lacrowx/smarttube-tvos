import Foundation

// MARK: - Home feed (tvOS Home screen)
//
// The tvOS Home screen shows a few featured videos and the rows of the viewer's `HomeLayout`.
// `HomeFeedComposer` builds both from the raw feeds in one pure function, so every rule (dedup,
// the featured mix) lives in one place and is unit-tested.

/// The app's own rows of the tvOS Home screen, in their default order.
public enum HomeRowKind: String, CaseIterable, Codable, Sendable {
    case continueWatching
    case subscriptions
    case shorts
    case playlists
    /// As the last row an endless grid that loads more as it scrolls; a row like the others
    /// further up.
    case recommended

    /// The row's title, in English: the key of its translations.
    public var title: String {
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
    public let source: HomeRowSource
    public var videos: [Video]
    public var playlists: [PlaylistInfo]
    /// Recommended for You as the last row: an endless grid, not a row.
    public var isGrid: Bool

    public var id: String { source.id }
    public var kind: HomeRowKind? { source.kind }

    public init(
        source: HomeRowSource, videos: [Video] = [], playlists: [PlaylistInfo] = [], isGrid: Bool = false
    ) {
        self.source = source
        self.videos = videos
        self.playlists = playlists
        self.isGrid = isGrid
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
    /// The rows that are on, in the viewer's order.
    public var rows: [HomeRowSource]
    /// The videos of the viewer's own rows, by `HomeRowSource.id`.
    public var ownRowVideos: [String: [Video]]
    /// Filters Recommended for You. Not the featured videos, which shouldn't change as more
    /// recommendations load.
    public var recommendedAge: RecommendedAge
    /// What Home leaves out everywhere.
    public var filter: FeedFilter

    public init(
        subscriptions: [Video] = [],
        recommendations: [Video] = [],
        historyPickIDs: Set<String> = [],
        history: [Video] = [],
        shorts: [Video] = [],
        playlists: [PlaylistInfo] = [],
        isSignedIn: Bool,
        showFeatured: Bool = true,
        rows: [HomeRowSource] = HomeRowKind.allCases.map(HomeRowSource.builtIn),
        ownRowVideos: [String: [Video]] = [:],
        recommendedAge: RecommendedAge = .anyTime,
        filter: FeedFilter = FeedFilter()
    ) {
        self.subscriptions = subscriptions
        self.recommendations = recommendations
        self.historyPickIDs = historyPickIDs
        self.history = history
        self.shorts = shorts
        self.playlists = playlists
        self.isSignedIn = isSignedIn
        self.showFeatured = showFeatured
        self.rows = rows
        self.ownRowVideos = ownRowVideos
        self.recommendedAge = recommendedAge
        self.filter = filter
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

    /// In progress or finished.
    private static func isStarted(_ video: Video) -> Bool {
        (video.watchProgress ?? 0) >= continueWatchingRange.lowerBound || isInProgress(video)
    }

    public static func compose(_ input: HomeFeedInput) -> HomeFeed {
        var input = input
        let filter = input.filter
        input.subscriptions = filter.forOwnChoice.apply(input.subscriptions)
        input.recommendations = filter.apply(input.recommendations)
        input.history = filter.forOwnChoice.apply(input.history)
        input.shorts = filter.apply(input.shorts)
        var seen = Set<String>()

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
        // `rows` keeps a video in one row only). Finished videos aren't recommended again.
        let recommendedVideos = input.recommendations.filter { !$0.isShort && !$0.isFinishedRemotely }

        // Featured: new (unstarted) uploads and recommendations, interleaved; one source fills
        // the other's slots when it runs short.
        // What was watched on this device only the history knows.
        let started = Set((input.history + subscriptionVideos).filter(isStarted).map(\.id))
        var newUploads = subscriptionVideos.filter { !started.contains($0.id) }[...]
        var picks = recommendedVideos.filter { !input.historyPickIDs.contains($0.id) && !started.contains($0.id) }[...]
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

        return HomeFeed(
            featured: featured,
            rows: rows(
                input, subscriptions: subscriptionVideos, recommended: recommendedVideos,
                featuredIDs: seen))
    }

    /// The rows in the viewer's order. Which of the app's rows keeps a video that several could show
    /// doesn't follow that order: above Subscriptions, Recommended would take its newest uploads,
    /// and more of them with every page. The viewer's own rows show all of their videos.
    private static func rows(
        _ input: HomeFeedInput, subscriptions: [Video], recommended: [Video], featuredIDs: Set<String>
    ) -> [HomeRow] {
        func candidates(for kind: HomeRowKind) -> [Video] {
            switch kind {
            case .continueWatching: return input.history.filter { !$0.isShort && isInProgress($0) }
            case .subscriptions: return subscriptions
            case .shorts: return input.subscriptions.filter(\.isShort) + input.shorts
            case .playlists: return []
            case .recommended: return recommended.filter(input.recommendedAge.includes)
            }
        }
        let sources = input.rows.filter { input.isSignedIn || $0.kind?.isPersonal != true }
        var seen = featuredIDs
        var videos: [HomeRowKind: [Video]] = [:]
        for kind in HomeRowKind.allCases where sources.contains(.builtIn(kind)) {
            videos[kind] = candidates(for: kind).filter { seen.insert($0.id).inserted }
        }
        // The row's header has the age filter's button, so filtering everything out keeps the row.
        let keepsRecommended = input.recommendedAge != .anyTime && !recommended.isEmpty
        return sources.compactMap { source in
            var row = HomeRow(source: source)
            switch source {
            case .builtIn(.playlists): row.playlists = watchLaterFirst(input.playlists)
            case .builtIn(let kind):
                row.videos = videos[kind] ?? []
                row.isGrid = kind == .recommended && source == sources.last
            case .channel, .playlist:
                row.videos = input.filter.forOwnChoice.apply(input.ownRowVideos[source.id] ?? [])
            case .topic:
                row.videos = input.filter.apply(input.ownRowVideos[source.id] ?? [])
            }
            let isEmpty = row.videos.isEmpty && row.playlists.isEmpty
            return isEmpty && !(source.kind == .recommended && keepsRecommended) ? nil : row
        }
    }

    private static func watchLaterFirst(_ playlists: [PlaylistInfo]) -> [PlaylistInfo] {
        playlists.filter { $0.id == PlaylistInfo.watchLaterID }
            + playlists.filter { $0.id != PlaylistInfo.watchLaterID }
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
