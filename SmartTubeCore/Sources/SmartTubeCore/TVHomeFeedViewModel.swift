import Foundation
import Observation
import os

private let tvHomeLog = Logger(subsystem: appSubsystem, category: "TVHome")

// MARK: - TVHomeFeedViewModel
//
// Loads the feeds behind the tvOS Home screen and publishes the composed `HomeFeed`.
// Subscriptions, YouTube's recommendations and the watch history come first (first paint);
// Shorts, playlists and the recommendations based on the watch history follow. The
// previous feed stays on screen during a refresh until the new first paint is ready.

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
    public var enabledRows: Set<HomeRowKind> { didSet { if enabledRows != oldValue { recompose() } } }
    public var hideShorts: Bool { didSet { if hideShorts != oldValue { recompose() } } }
    /// Channels left out of Home (`AppSettings.blockedChannels`).
    public var blockedChannelIDs: Set<String> = [] {
        didSet { if blockedChannelIDs != oldValue { recompose() } }
    }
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

    private struct Sources {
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
    }

    private let api: any InnerTubeAPIProtocol
    /// Videos started on this device, newest first, with their progress here. YouTube doesn't
    /// reliably credit the app's playback to the account's history, so Continue Watching
    /// starts with these.
    private let localHistory: @MainActor () async -> [Video]
    private var hasAuthToken = false
    private var authToken: String?
    /// The last load's signed-in requests failed (e.g. an expired token after the TV slept).
    private var lastLoadFailed = false
    private var sources = Sources()
    private var recommendationsToken: String?
    /// Videos whose related videos already went into Recommended. YouTube's TV feed ends after
    /// a page or two; Recommended then continues with the remaining `historyPicks`, then with
    /// related videos of the recommendations themselves.
    private var usedRelatedSeeds = Set<String>()
    /// The next of `trendingTopics` to fetch.
    private var nextTrendingTopic = 0
    private var isLoadingMoreRecommended = false
    private var loadTask: Task<Void, Never>?
    /// Bumped by every `load()`. Work started for an earlier load (a Recommended page, Continue
    /// Watching, a subscription refetch) checks it after each request and drops its answer:
    /// it may carry an old continuation token or the previous account's videos.
    private var loadGeneration = 0
    private var observerTasks: [Task<Void, Never>] = []

    public init(
        api: any InnerTubeAPIProtocol,
        enabledRows: Set<HomeRowKind> = Set(HomeRowKind.allCases),
        hideShorts: Bool = false,
        localHistory: @escaping @MainActor () async -> [Video] = TVHomeFeedViewModel.deviceHistory
    ) {
        self.api = api
        self.localHistory = localHistory
        self.enabledRows = enabledRows
        self.hideShorts = hideShorts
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
        return hasLoadedEveryRow ? .nothingToShow : .loading
    }

    // MARK: - Loading

    /// Signs in or out; reloads when the signed-in state changes, and on a token refresh
    /// after a load that failed (the old token had expired).
    public func updateAuthToken(_ token: String?) async {
        let wasSignedIn = hasAuthToken
        let tokenChanged = token != authToken
        hasAuthToken = token != nil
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
            // Signed out too: what was watched on this device isn't recommended either. Read last,
            // so a history cleared while the feeds loaded is gone.
            let localVideos = await localHistory()
            guard !Task.isCancelled else { return }
            let subs = subsResult ?? []
            lastLoadFailed = signedIn && subsResult == nil
            var next = Sources()
            next.subscriptions = subs
            next.accountHistory = watched
            next.history = Self.merging(local: localVideos, account: watched)
            recommendationsToken = recs.token
            usedRelatedSeeds = []
            nextTrendingTopic = recs.usedTrending ? 1 : 0
            sources = next
            appendRecommendations(recs.videos)
            recompose()
            isLoading = false
            loadedAt = Date()
            let newestSubs = subs.prefix(3).map { $0.publishedTimeText ?? "?" }.joined(separator: ", ")
            tvHomeLog.notice(
                "first paint: subs=\(subs.count) (newest: \(newestSubs, privacy: .public)) recs=\(recs.videos.count) history=\(self.sources.history.count) failed=\(self.lastLoadFailed)"
            )

            sources.shorts = await shorts
            guard !Task.isCancelled else { return }
            recompose()

            if signedIn {
                async let playlists = Self.playlists(api)
                let picks = await Self.historyPicks(api, history: sources.history)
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

    /// Called when the Recommended row nears its end.
    public func loadMoreRecommended() {
        // While a load replaces the feed, a page of the old one would mix into the new one.
        guard !isLoadingMoreRecommended, !isLoading, hasMoreRecommendations else { return }
        Task { await loadNextRecommendationPage() }
    }

    private var hasMoreRecommendations: Bool {
        recommendationsToken != nil || !sources.historyPicks.isEmpty || nextRelatedSeed() != nil
            || nextTrendingTopic < Self.trendingTopics.count
    }

    private var visibleRecommendedCount: Int { feed.rows.first { $0.kind == .recommended }?.videos.count ?? 0 }

    /// The next recommendation to fetch related videos for.
    private func nextRelatedSeed() -> Video? {
        sources.recommendations.first {
            !$0.isShort && !usedRelatedSeeds.contains($0.id)
        }
    }

    public func cancel() {
        loadTask?.cancel()
        observerTasks.forEach { $0.cancel() }
    }

    // MARK: - Composition

    private func recompose() {
        var rows = enabledRows
        // Whatever was saved while Home Rows had a Shorts switch, Hide Shorts decides.
        if hideShorts { rows.remove(.shorts) } else { rows.insert(.shorts) }
        feed = HomeFeedComposer.compose(
            HomeFeedInput(
                subscriptions: sources.subscriptions,
                recommendations: sources.recommendations,
                historyPickIDs: sources.historyPickIDs,
                history: sources.history,
                shorts: hideShorts ? [] : sources.shorts,
                playlists: sources.playlists,
                isSignedIn: hasAuthToken,
                showFeatured: showFeatured,
                enabledRows: rows,
                recommendedAge: recommendedAge,
                blockedChannelIDs: blockedChannelIDs))
    }

    /// Adds new videos (no Shorts, nothing already watched or there) to Recommended, a watch
    /// history pick after each.
    private func appendRecommendations(_ videos: [Video]) {
        var known = Set((sources.recommendations + sources.history).map(\.id))
        for video in videos.filter({ !$0.isShort && known.insert($0.id).inserted }) {
            sources.recommendations.append(video)
            appendHistoryPick(known: &known)
        }
    }

    /// Adds the next watch history pick that isn't `known` to Recommended and returns it.
    @discardableResult
    private func appendHistoryPick(known: inout Set<String>) -> Video? {
        while let pick = sources.historyPicks.popFirst() {
            guard known.insert(pick.id).inserted else { continue }
            sources.recommendations.append(pick)
            sources.historyPickIDs.insert(pick.id)
            return pick
        }
        return nil
    }

    /// Pages recommendations until enough show. An age filter can need more than YouTube's feed
    /// and the watch history picks.
    private func fillRecommendations() async {
        let generation = loadGeneration
        var pages = 1
        while pages < Self.maxRecommendationPages, generation == loadGeneration,
            recommendationsToken != nil || !sources.historyPicks.isEmpty
                || (recommendedAge != .anyTime && hasMoreRecommendations),
            !Task.isCancelled
        {
            guard visibleRecommendedCount < Self.recommendedTarget else { return }
            await loadNextRecommendationPage()
            pages += 1
        }
    }

    /// Fetches until two more grid lines show: YouTube's next page while there is one, then
    /// the watch history picks, then related videos. A fetch whose videos are all filtered out
    /// doesn't end paging (no new card would appear to ask for more).
    private func loadNextRecommendationPage() async {
        guard !isLoadingMoreRecommended else { return }
        isLoadingMoreRecommended = true
        let generation = loadGeneration
        // A newer load has reset the flag and may have set it again for its own page.
        defer { if generation == loadGeneration { isLoadingMoreRecommended = false } }
        let before = visibleRecommendedCount
        for _ in 0..<Self.maxFetchesPerLoad where !Task.isCancelled {
            let videos: [Video]
            let source: String
            let hasTrending = nextTrendingTopic < Self.trendingTopics.count
            if let token = recommendationsToken {
                let page = await Self.recommendations(api, token: token, trendingTopic: nil)
                guard generation == loadGeneration else { return }
                recommendationsToken = page.token
                videos = page.videos
                source = "feed page"
            } else if !sources.historyPicks.isEmpty {
                var known = Set((sources.recommendations + sources.history).map(\.id))
                var shown = 0
                while shown < Self.loadMoreTarget, let pick = appendHistoryPick(known: &known) {
                    if recommendedAge.includes(pick) { shown += 1 }
                }
                videos = []
                source = "watch history"
            } else if let seed = nextRelatedSeed() {
                // Related videos of the recommendations come first: they follow the viewer's
                // taste. Trending (most viewed this week, worldwide) is only a last resort.
                usedRelatedSeeds.insert(seed.id)
                let related = (try? await api.fetchNextInfo(videoId: seed.id).relatedVideos) ?? []
                guard generation == loadGeneration else { return }
                videos = related
                source = "related"
            } else if hasTrending {
                let topic = Self.trendingTopics[nextTrendingTopic]
                nextTrendingTopic += 1
                let trending = await Self.trending(api, topic: topic)
                guard generation == loadGeneration else { return }
                videos = trending
                source = "trending \(topic)"
            } else {
                break
            }
            appendRecommendations(videos)
            recompose()
            tvHomeLog.notice(
                "recommendations \(source, privacy: .public): \(videos.count) videos, visible=\(self.visibleRecommendedCount)"
            )
            if visibleRecommendedCount >= before + Self.loadMoreTarget { break }
        }
    }

    // MARK: - Feed hiding ("Not interested", "Don't recommend channel")

    private func observeFeedHideNotifications() {
        observerTasks.append(
            observeNotifications(named: .hideVideoFromFeed, for: self) { owner, note in
                guard let id = note.userInfo?["videoId"] as? String else { return }
                owner.remove { $0.id == id }
            })
        observerTasks.append(
            observeNotifications(named: .hideChannelFromFeed, for: self) { owner, note in
                guard let id = note.userInfo?["channelId"] as? String else { return }
                owner.remove { $0.channelId == id }
            })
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
            observeNotifications(named: .accountDidChange, for: self) { owner, note in
                owner.reloadForAccountChange(signedIn: note.userInfo?["signedIn"] as? Bool ?? false)
            })
    }

    /// Another account, or none. Settings, where that happens, is another tab: Home doesn't see
    /// the token change, and a new token alone looks like a refresh.
    func reloadForAccountChange(signedIn: Bool) {
        hasAuthToken = signedIn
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
        recompose()
    }

    // MARK: - Fetching (nonisolated so requests overlap)

    /// `nil` when the request failed.
    nonisolated private static func subscriptions(_ api: any InnerTubeAPIProtocol) async -> [Video]? {
        do { return try await api.fetchSubscriptions().videos } catch {
            tvHomeLog.error("subscriptions failed: \(error.localizedDescription)")
            return nil
        }
    }

    struct RecommendationsPage: Sendable {
        var videos: [Video]
        var token: String?
        /// The page is a trending topic's (YouTube's feed was empty).
        var usedTrending = false
    }

    /// YouTube's home feed. When it's empty (signed out, or no watch history yet), the
    /// `trendingTopic` page instead (`usedTrending`).
    nonisolated private static func recommendations(
        _ api: any InnerTubeAPIProtocol, token: String?, trendingTopic: String?
    ) async -> RecommendationsPage {
        do {
            let rows = try await api.fetchHomeRows(continuationToken: token)
            var seen = Set<String>()
            let videos = rows.flatMap(\.videos).filter { seen.insert($0.id).inserted }
            let next = rows.last(where: { $0.nextPageToken != nil })?.nextPageToken
            if videos.isEmpty, let trendingTopic {
                return RecommendationsPage(videos: await trending(api, topic: trendingTopic), usedTrending: true)
            }
            return RecommendationsPage(videos: videos, token: next)
        } catch {
            tvHomeLog.error("recommendations failed: \(error.localizedDescription)")
            return RecommendationsPage(videos: [])
        }
    }

    /// This week's most viewed videos about `topic`.
    nonisolated private static func trending(_ api: any InnerTubeAPIProtocol, topic: String) async -> [Video] {
        var filter = SearchFilter()
        filter.sortOrder = .viewCount
        filter.uploadDate = .thisWeek
        filter.type = .video
        do {
            return try await api.search(query: topic, continuationToken: nil, filter: filter).videos
        } catch {
            tvHomeLog.error("trending \(topic, privacy: .public) failed: \(error.localizedDescription)")
            return []
        }
    }

    nonisolated private static func shorts(_ api: any InnerTubeAPIProtocol) async -> [Video] {
        (try? await api.fetchShorts().videos) ?? []
    }

    nonisolated private static func history(_ api: any InnerTubeAPIProtocol) async -> [Video] {
        (try? await api.fetchHistory().videos) ?? []
    }

    nonisolated private static func playlists(_ api: any InnerTubeAPIProtocol) async -> [PlaylistInfo] {
        (try? await api.fetchUserPlaylists()) ?? []
    }

    /// Related videos of the most recently watched videos (one per channel), taking turns.
    nonisolated private static func historyPicks(
        _ api: any InnerTubeAPIProtocol, history: [Video]
    ) async -> [Video] {
        // By title: a channel's ID is missing or an @handle in some feeds.
        var channels = Set<String>()
        let seeds = history.filter {
            !$0.isShort && channels.insert($0.channelTitle.isEmpty ? $0.id : $0.channelTitle).inserted
        }
        .prefix(relatedSourceCount)
        return await withTaskGroup(of: (Int, [Video]).self) { group in
            for (index, seed) in seeds.enumerated() {
                group.addTask {
                    let videos = (try? await api.fetchNextInfo(videoId: seed.id).relatedVideos) ?? []
                    return (index, videos.filter { !$0.isShort })
                }
            }
            var lists = Array(repeating: [Video](), count: seeds.count)
            for await (index, videos) in group { lists[index] = videos }
            return HomeFeedComposer.interleaved(lists)
        }
    }
}
