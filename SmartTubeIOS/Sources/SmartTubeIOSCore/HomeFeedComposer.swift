import Foundation

// MARK: - Home feed (tvOS Home screen)
//
// The tvOS Home screen shows a few featured videos and a fixed list of rows. `HomeFeedComposer`
// builds both from the raw feeds in one pure function, so every rule (dedup, the subscribed-channel
// filter, the featured mix) lives in one place and is unit-tested.

/// The rows of the tvOS Home screen, in display order.
public enum HomeRowKind: String, CaseIterable, Codable, Sendable {
    case continueWatching
    case subscriptions
    case becauseYouWatched
    case shorts
    case playlists
    /// Last: an endless grid that loads more as it scrolls.
    case recommended

    /// Shown in Settings › Home rows.
    public var settingsTitle: String {
        switch self {
        case .continueWatching: return "Continue Watching"
        case .subscriptions: return "New from Subscriptions"
        case .recommended: return "Recommended for You"
        case .becauseYouWatched: return "Because You Watched"
        case .shorts: return "Shorts"
        case .playlists: return "Playlists"
        }
    }

    /// Rows that need a signed-in account.
    var isPersonal: Bool {
        switch self {
        case .continueWatching, .subscriptions, .becauseYouWatched, .playlists: return true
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

public struct HomeRow: Identifiable, Sendable {
    public let id: String
    public let kind: HomeRowKind
    public let title: String
    /// What fits on Home.
    public var videos: [Video]
    /// What See All shows: `videos` plus what Home leaves out (Because You Watched shows 8).
    public var allVideos: [Video]
    public var playlists: [PlaylistInfo]
    /// Because You Watched: the watched video the row is based on.
    public let relatedSourceID: String?

    public init(
        id: String, kind: HomeRowKind, title: String, videos: [Video] = [], allVideos: [Video]? = nil,
        playlists: [PlaylistInfo] = [], relatedSourceID: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.videos = videos
        self.allVideos = allVideos ?? videos
        self.playlists = playlists
        self.relatedSourceID = relatedSourceID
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
    /// Related videos of one recently watched video.
    public struct Related: Sendable {
        public let source: Video
        public let videos: [Video]

        public init(source: Video, videos: [Video]) {
            self.source = source
            self.videos = videos
        }
    }

    public var subscriptions: [Video]
    public var recommendations: [Video]
    public var history: [Video]
    public var related: [Related]
    public var shorts: [Video]
    public var playlists: [PlaylistInfo]
    public var subscribedChannelIDs: Set<String>
    public var isSignedIn: Bool
    public var enabledRows: Set<HomeRowKind>
    /// Watched videos whose Because You Watched row the user hid.
    public var hiddenRelatedSources: Set<String>

    public init(
        subscriptions: [Video] = [],
        recommendations: [Video] = [],
        history: [Video] = [],
        related: [Related] = [],
        shorts: [Video] = [],
        playlists: [PlaylistInfo] = [],
        subscribedChannelIDs: Set<String> = [],
        isSignedIn: Bool,
        enabledRows: Set<HomeRowKind> = Set(HomeRowKind.allCases),
        hiddenRelatedSources: Set<String> = []
    ) {
        self.subscriptions = subscriptions
        self.recommendations = recommendations
        self.history = history
        self.related = related
        self.shorts = shorts
        self.playlists = playlists
        self.subscribedChannelIDs = subscribedChannelIDs
        self.isSignedIn = isSignedIn
        self.enabledRows = enabledRows
        self.hiddenRelatedSources = hiddenRelatedSources
    }
}

public enum HomeFeedComposer {
    /// How many featured videos, and the subscription/recommendation pattern they follow.
    static let featuredPattern: [FeaturedVideo.Source] = [
        .subscription, .recommended, .subscription, .recommended, .subscription,
    ]
    /// Continue Watching: started but not finished.
    static let continueWatchingRange: ClosedRange<Double> = 0.05...0.95
    static let watchLaterPlaylistID = "WL"
    /// Two grid lines of four on the Home screen, the last slot being See All.
    static let becauseYouWatchedLimit = 7

    public static func compose(_ input: HomeFeedInput) -> HomeFeed {
        var seen = Set<String>()
        /// The first `limit` videos not shown yet; only those count as shown.
        func take(_ videos: [Video], limit: Int) -> [Video] {
            var kept: [Video] = []
            for video in videos where kept.count < limit && seen.insert(video.id).inserted {
                kept.append(video)
            }
            return kept
        }

        let signedIn = input.isSignedIn
        let isDiscovery: (Video) -> Bool = { video in
            guard signedIn, let channelId = video.channelId else { return true }
            return !input.subscribedChannelIDs.contains(channelId)
        }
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
        // `take` keeps a video in one row only).
        let recommendedVideos = input.recommendations.filter { !$0.isShort }

        // Featured: new (unstarted) uploads and recommendations, interleaved; one source fills
        // the other's slots when it runs short.
        var newUploads = subscriptionVideos.filter { ($0.watchProgress ?? 0) < continueWatchingRange.lowerBound }[...]
        var picks = recommendedVideos[...]
        var featured: [FeaturedVideo] = []
        for wanted in featuredPattern {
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
        func add(
            _ kind: HomeRowKind, id: String? = nil, title: String, videos: [Video], limit: Int = .max,
            relatedSourceID: String? = nil
        ) {
            guard input.enabledRows.contains(kind), signedIn || !kind.isPersonal else { return }
            let kept = take(videos, limit: limit)
            guard !kept.isEmpty else { return }
            // See All keeps what Home dropped for the limit, not what other rows already show.
            var listed = seen
            let all = limit == .max ? kept : kept + videos.filter { listed.insert($0.id).inserted }
            rows.append(
                HomeRow(
                    id: id ?? kind.rawValue, kind: kind, title: title, videos: kept, allVideos: all,
                    relatedSourceID: relatedSourceID))
        }

        add(
            .continueWatching, title: HomeRowKind.continueWatching.settingsTitle,
            videos: input.history.filter {
                !$0.isShort && continueWatchingRange.contains($0.watchProgress ?? 0)
            })
        add(.subscriptions, title: HomeRowKind.subscriptions.settingsTitle, videos: subscriptionVideos)
        for related in input.related where !input.hiddenRelatedSources.contains(related.source.id) {
            add(
                .becauseYouWatched, id: "becauseYouWatched-\(related.source.id)",
                title: "Because You Watched “\(related.source.title)”",
                videos: related.videos.filter { !$0.isShort && isDiscovery($0) }, limit: becauseYouWatchedLimit,
                relatedSourceID: related.source.id)
        }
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

        add(.recommended, title: HomeRowKind.recommended.settingsTitle, videos: recommendedVideos)

        return HomeFeed(featured: featured, rows: rows)
    }

    private static func popUnseen(_ queue: inout ArraySlice<Video>, seen: Set<String>) -> Video? {
        while let candidate = queue.popFirst() {
            if !seen.contains(candidate.id) { return candidate }
        }
        return nil
    }
}
