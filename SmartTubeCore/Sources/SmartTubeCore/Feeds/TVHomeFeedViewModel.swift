import Foundation
import Observation
import os

private let tvHomeLog = Logger(subsystem: appSubsystem, category: "TVHome")

// MARK: - TVHomeFeedViewModel
//
// Loads the feeds behind the tvOS Home screen and publishes the composed `HomeFeed`.
// Subscriptions, YouTube's recommendations and the watch history come first (first paint);
// Shorts, playlists, the viewer's own rows and the recommendations based on the watch history
// follow. The previous feed stays on screen during a refresh until the new first paint is ready.

@MainActor
@Observable
public final class TVHomeFeedViewModel {

    public private(set) var feed = HomeFeed()
    public private(set) var isLoading = false
    /// The last time a load finished its first paint.
    public private(set) var loadedAt: Date?
    /// The requests that follow the first paint (Shorts, playlists) have finished too.
    private var hasLoadedEveryRow = false
    /// Setting these recomposes the feed only when the value changes: a recompose redraws Home.
    public var showFeatured = true { didSet { if showFeatured != oldValue { recompose() } } }
    public var layout: HomeLayout {
        didSet {
            guard layout != oldValue else { return }
            recompose()
            loadMissingOwnRows()
        }
    }
    /// What Home leaves out in every row. The Shorts row goes with Hide Shorts.
    public var filter: FeedFilter { didSet { if filter != oldValue { filterDidChange(from: oldValue) } } }
    /// How old the videos in Recommended for You may be.
    public var recommendedAge = RecommendedAge.anyTime {
        didSet {
            guard recommendedAge != oldValue else { return }
            recompose()
            // A load under way fills Recommended itself.
            guard loadedAt != nil, !isLoading else { return }
            Task { await fillRecommendations() }
        }
    }
    /// Where the related videos in Recommended come from (`NextInfo.relatedVideos(moreResolutionBadges:)`).
    public var moreResolutionBadges = false {
        didSet { if moreResolutionBadges != oldValue, hasAuthToken, loadedAt != nil || isLoading { load() } }
    }

    /// Recommended for You is paged until this many videos show, at most
    /// `maxRecommendationPages` pages.
    static let recommendedTarget = 20
    static let maxRecommendationPages = 3
    /// One "load more" fetches until this many more Recommended videos show (two grid
    /// lines), at most `maxFetchesPerLoad` requests.
    static let loadMoreTarget = 8
    static let maxFetchesPerLoad = 10
    /// How many recently watched videos (each of another channel) Recommended mixes in related
    /// videos of.
    nonisolated static let relatedSourceCount = 10
    /// Popular this week (YouTube has no Trending page any more): each topic is searched,
    /// sorted by views. Signed out with no feed, Recommended starts with these; otherwise they are
    /// only used once related videos of the recommendations run out.
    nonisolated static let trendingTopics = ["music", "gaming", "news", "sports", "comedy", "movies", "science"]

    struct Sources {
        var subscriptions: [Video] = []
        /// What Recommended shows, only ever added to at the end so cards don't move.
        var recommendations: [Video] = []
        /// The ones among `recommendations` that were `historyPicks`.
        var historyPickIDs: Set<String> = []
        /// Related videos of the watch history, still to be mixed into `recommendations`.
        var historyPicks: ArraySlice<Video> = []
        /// The watch history: this device's merged with `accountHistory`.
        var history: [Video] = []
        /// The account's part of `history`, which stays when this device's is cleared.
        var accountHistory: [Video] = []
        var shorts: [Video] = []
        var playlists: [PlaylistInfo] = []
        /// The viewer's own rows, by `HomeRowSource.id`.
        var ownRows: [String: OwnRow] = [:]
    }

    let api: any InnerTubeAPIProtocol
    /// Videos started on this device, newest first, with their progress here. YouTube doesn't
    /// reliably credit the app's playback to the account's history, so Continue Watching
    /// starts with these.
    private let localHistory: @MainActor () async -> [Video]
    let lookUpAIChannels: AIChannelStore.LookUp
    private var hasAuthToken = false
    private var authToken: String?
    /// The last load's signed-in requests failed (e.g. an expired token after the TV slept).
    private var lastLoadFailed = false
    /// `sources` are the previous account's, until the first load for this one is there.
    private(set) var showsPreviousAccount = false
    var sources = Sources()
    var recommendationsToken: String?
    /// Videos whose related videos already went into Recommended. YouTube's TV feed ends after
    /// a page or two; Recommended then continues with the remaining `historyPicks`, then with
    /// related videos of the recommendations themselves.
    var usedRelatedSeeds = Set<String>()
    /// The next of `trendingTopics` to fetch.
    var nextTrendingTopic = 0
    var isLoadingMoreRecommended = false
    /// The viewer's own rows with a request under way, by `HomeRowSource.id`.
    var loadingOwnRows = Set<String>()
    private var loadTask: Task<Void, Never>?
    /// Bumped by every `load()`. Work started for an earlier load (a Recommended page, Continue
    /// Watching, a subscription refetch) checks it after each request and drops its answer:
    /// it may carry an old continuation token or the previous account's videos.
    private(set) var loadGeneration = 0
    private var observerTasks: [Task<Void, Never>] = []

    public init(
        api: any InnerTubeAPIProtocol,
        layout: HomeLayout = HomeLayout(),
        filter: FeedFilter = FeedFilter(),
        localHistory: @escaping @MainActor () async -> [Video] = TVHomeFeedViewModel.deviceHistory,
        lookUpAIChannels: @escaping AIChannelStore.LookUp = AIChannelStore.shared.lookUp
    ) {
        self.api = api
        self.localHistory = localHistory
        self.lookUpAIChannels = lookUpAIChannels
        self.layout = layout
        self.filter = filter
        observeFeedHideNotifications()
    }

    // MARK: - Empty feed

    public enum EmptyReason: Equatable, Sendable {
        case loading
        case failed
        /// Videos loaded, but the featured videos are off and no enabled row has any.
        case nothingToShow
    }

    /// Why Home is empty; nil when it isn't.
    public var emptyReason: EmptyReason? {
        guard feed.featured.isEmpty, feed.rows.isEmpty else { return nil }
        if isLoading || loadedAt == nil { return .loading }
        // Not the history: this device's part of it is there without a connection.
        if sources.subscriptions.isEmpty, sources.recommendations.isEmpty { return .failed }
        return hasLoadedEveryRow && loadingOwnRows.isEmpty ? .nothingToShow : .loading
    }

    // MARK: - Loading

    /// Signs in or out; reloads when the signed-in state changes, and on a token refresh
    /// after a load that failed (the old token had expired).
    public func updateAuthToken(_ token: String?) async {
        let wasSignedIn = hasAuthToken
        let tokenChanged = token != authToken
        hasAuthToken = token != nil
        if hasAuthToken != wasSignedIn { showsPreviousAccount = true }
        authToken = token
        await api.setAuthToken(token)
        // The first load still under way, with this token: starting over would send every request
        // a second time.
        let isFirstLoad = loadedAt == nil && (!isLoading || tokenChanged)
        if hasAuthToken != wasSignedIn || isFirstLoad || (tokenChanged && lastLoadFailed) { load() }
    }

    public func load() {
        loadTask?.cancel()
        loadGeneration += 1
        // A page still loading for the previous feed must not hold up this one's.
        isLoadingMoreRecommended = false
        isLoading = true
        hasLoadedEveryRow = false
        reloadOwnRows()
        let signedIn = hasAuthToken
        let api = self.api
        loadTask = Task {
            // First paint: subscriptions, recommendations, watch history (what was watched
            // isn't recommended).
            async let subscriptions = signedIn ? Self.subscriptions(api) : []
            async let accountHistory = signedIn ? Self.history(api) : []
            async let recommendations = Self.recommendations(api, token: nil, trendingTopic: Self.trendingTopics[0])
            async let shorts = Self.shorts(api)
            let (subsResult, watched, recs) = await (subscriptions, accountHistory, recommendations)
            let aiChannels = await lookUpAIChannels(recs.videos)
            // Signed out too: what was watched on this device isn't recommended either. Read last,
            // so a history cleared while the feeds loaded is gone.
            let localVideos = await localHistory()
            guard !Task.isCancelled else { return }
            let subs = subsResult ?? []
            lastLoadFailed = signedIn && subsResult == nil
            if recs.failed, !signedIn || subsResult == nil, keepFeedAfterFailedLoad() { return }
            var next = Sources()
            next.subscriptions = subs
            next.accountHistory = watched
            next.history = Self.merging(local: localVideos, account: watched)
            next.ownRows = sources.ownRows
            if !showsPreviousAccount {
                // Until this load's are there: either row can be at the top, and everything below
                // would move up and down again.
                next.shorts = sources.shorts
                next.playlists = sources.playlists
            }
            sources = next
            filter.aiChannels = aiChannels
            showsPreviousAccount = false
            startRecommendations(with: recs)
            recompose()
            isLoading = false
            loadedAt = Date()
            let newestSubs = subs.prefix(3).map { $0.publishedTimeText ?? "?" }.joined(separator: ", ")
            tvHomeLog.notice(
                "first paint: subs=\(subs.count) (newest: \(newestSubs, privacy: .public)) recs=\(recs.videos.count) history=\(self.sources.history.count) failed=\(self.lastLoadFailed)"
            )

            let shortsVideos = await shorts
            guard !Task.isCancelled else { return }
            sources.shorts = shortsVideos
            recompose()

            if signedIn {
                async let playlists = Self.playlists(api)
                let picks = await historyPicks(history: sources.history)
                let userPlaylists = await playlists
                guard !Task.isCancelled else { return }
                // Mixed into what is already there, once: from here on cards stay put.
                let shown = sources.recommendations
                sources.recommendations = []
                sources.historyPicks = picks[...]
                appendRecommendations(shown)
                sources.playlists = userPlaylists
                recompose()
            }
            hasLoadedEveryRow = true
            await fillRecommendations()
        }
    }

    /// Ends a load that got nothing with the feed as it is. `loadedAt` stays too, so the next visit
    /// tries again. False when there is no feed of this account to keep.
    private func keepFeedAfterFailedLoad() -> Bool {
        guard loadedAt != nil, !showsPreviousAccount,
            !(sources.subscriptions.isEmpty && sources.recommendations.isEmpty)
        else { return false }
        isLoading = false
        hasLoadedEveryRow = true
        tvHomeLog.notice("load failed: the last feed stays")
        return true
    }

    /// Reloads when the last load is older than `threshold` (default 15 min). The first
    /// load belongs to `updateAuthToken`, which knows whether the user is signed in.
    public func refreshIfStale(threshold: TimeInterval = 15 * 60) {
        guard !isLoading, let loadedAt else { return }
        if Date().timeIntervalSince(loadedAt) > threshold { load() }
    }

    /// Updates Continue Watching after a video was watched (back from the player): this
    /// device's progress first, then the account's history again.
    public func refreshContinueWatching() {
        guard hasAuthToken, loadedAt != nil else { return }
        let api = self.api
        let generation = loadGeneration
        Task {
            let local = await localHistory()
            guard generation == loadGeneration else { return }
            sources.history = Self.merging(local: local, account: sources.accountHistory)
            recompose()
            let account = await Self.history(api)
            // Read again: the player saves the final position as it closes, which can land
            // after the first read.
            let latest = await localHistory()
            guard generation == loadGeneration else { return }
            if !account.isEmpty { sources.accountHistory = account }
            sources.history = Self.merging(local: latest, account: sources.accountHistory)
            recompose()
        }
    }

    /// This device's watch history was cleared: its videos leave Continue Watching at once. A
    /// load under way reads the history only once its feeds are there.
    private func dropClearedHistory() {
        let generation = loadGeneration
        Task {
            let local = await localHistory()
            guard generation == loadGeneration else { return }
            sources.history = Self.merging(local: local, account: sources.accountHistory)
            recompose()
        }
    }

    /// This device's history first (newest first), then the account's videos not in it. A
    /// video's progress on this device wins: the account's lags behind or is missing.
    nonisolated static func merging(local: [Video], account: [Video]) -> [Video] {
        let localIDs = Set(local.map(\.id))
        let accountByID = Dictionary(account.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let merged = local.map { video in
            guard let fromAccount = accountByID[video.id] else { return video }
            var merged = fromAccount
            merged.watchProgress = video.watchProgress ?? fromAccount.watchProgress
            return merged
        }
        return merged + account.filter { !localIDs.contains($0.id) }
    }

    /// The default `localHistory`: `LocalWatchHistoryStore`'s videos with their saved
    /// progress from `VideoStateStore` (nil when none is saved, e.g. finished).
    public static func deviceHistory() async -> [Video] {
        var videos: [Video] = []
        for entry in LocalWatchHistoryStore.shared.entries.prefix(localHistoryLimit) {
            var video = entry.video
            video.watchProgress = await VideoStateStore.shared.state(for: video.id)?.watchedFraction
            videos.append(video)
        }
        return videos
    }

    /// How many of this device's recent videos Continue Watching looks at.
    static let localHistoryLimit = 50

    public func cancel() {
        loadTask?.cancel()
        observerTasks.forEach { $0.cancel() }
    }

    // MARK: - Composition

    func recompose() {
        let rows = layout.rows.filter { $0.isOn && !(filter.hidesShorts && $0.source == .builtIn(.shorts)) }
        feed = HomeFeedComposer.compose(
            HomeFeedInput(
                subscriptions: sources.subscriptions,
                recommendations: sources.recommendations,
                historyPickIDs: sources.historyPickIDs,
                history: sources.history,
                shorts: sources.shorts,
                playlists: sources.playlists,
                isSignedIn: hasAuthToken,
                showFeatured: showFeatured,
                rows: rows.map(\.source),
                ownRowVideos: sources.ownRows.mapValues(\.videos),
                recommendedAge: recommendedAge,
                filter: filter))
    }

    // MARK: - Feed hiding ("Not interested", "Don't recommend channel")

    private func observeFeedHideNotifications() {
        observerTasks += observeFeedHides(for: self) { owner, isHidden in owner.remove(where: isHidden) }
        observerTasks += observeOwnPlaylistChanges()
        observerTasks.append(
            observeNotifications(named: .subscriptionsDidChange, for: self) { owner, note in
                guard let id = note.userInfo?["channelId"] as? String else { return }
                let subscribed = note.userInfo?["subscribed"] as? Bool ?? false
                owner.applySubscriptionChange(channelId: id, subscribed: subscribed)
            })
        observerTasks.append(
            observeNotifications(named: .localWatchHistoryDidClear, for: self) { owner, note in
                guard note.object as? LocalWatchHistoryStore === LocalWatchHistoryStore.shared else { return }
                owner.dropClearedHistory()
            })
        observerTasks.append(
            observeAccountChanges(for: self) { owner, signedIn in owner.reloadForAccountChange(signedIn: signedIn) })
    }

    /// Another account, or none. Settings, where that happens, is another tab: Home doesn't see
    /// the token change, and a new token alone looks like a refresh.
    func reloadForAccountChange(signedIn: Bool) {
        hasAuthToken = signedIn
        showsPreviousAccount = true
        load()
    }

    /// A subscribe/unsubscribe made in this app: an unsubscribed channel's videos leave the
    /// Subscriptions row at once; after a subscribe the row is fetched again.
    func applySubscriptionChange(channelId: String, subscribed: Bool) {
        guard hasAuthToken, loadedAt != nil else { return }
        guard subscribed else {
            sources.subscriptions.removeAll { $0.channelId == channelId }
            recompose()
            return
        }
        let api = self.api
        let generation = loadGeneration
        Task {
            guard let subscriptions = await Self.subscriptions(api), generation == loadGeneration else { return }
            sources.subscriptions = subscriptions
            recompose()
        }
    }

    private func remove(where shouldRemove: (Video) -> Bool) {
        sources.subscriptions.removeAll(where: shouldRemove)
        sources.recommendations.removeAll(where: shouldRemove)
        sources.history.removeAll(where: shouldRemove)
        sources.accountHistory.removeAll(where: shouldRemove)
        sources.shorts.removeAll(where: shouldRemove)
        sources.historyPicks.removeAll(where: shouldRemove)
        for id in sources.ownRows.keys { sources.ownRows[id]?.videos.removeAll(where: shouldRemove) }
        recompose()
    }
}
