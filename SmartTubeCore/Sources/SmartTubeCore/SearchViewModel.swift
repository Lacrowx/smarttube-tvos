import Foundation
import Observation
import os

private let searchLog = Logger(subsystem: appSubsystem, category: "Search")

// MARK: - SearchViewModel
//
// Mirrors the Android `SearchPresenter`.

@MainActor
@Observable
public final class SearchViewModel {

    public var query: String = ""
    public var filter: SearchFilter = .default
    public private(set) var results: [Video] = []
    public private(set) var suggestions: [String] = []
    public private(set) var history: [SearchHistoryEntry] = []
    public private(set) var isLoading: Bool = false
    public var error: Error?

    private let api: any InnerTubeAPIProtocol
    private let historyStore: SearchHistoryStore
    private var nextPageToken: String?
    private var searchTask: Task<Void, Never>?
    /// Bumped by every new search: a replaced search may still answer, and must then leave
    /// the results, page token and spinner to the newer one.
    private var searchGeneration = 0
    private var suggestTask: Task<Void, Never>?
    private var hideObserverTasks: [Task<Void, Never>] = []

    private static let recommendedTerms: [String] = [
        "new music", "news today", "cooking recipes", "travel vlog",
        "programming tutorial", "workout", "movie trailer", "lofi hip hop",
        "documentary", "gaming highlights",
    ]

    public init(api: any InnerTubeAPIProtocol, historyStore: SearchHistoryStore = .shared) {
        self.api = api
        self.historyStore = historyStore
        suggestions = Self.recommendedTerms
        Task { await loadHistory() }
        observeFeedHideNotifications()
    }

    /// Call from `.task(id: query)` in the view to debounce live suggestions.
    /// When `q` is empty, restores the recommended terms immediately.
    public func updateSuggestions(for q: String) async {
        searchLog.debug("[Suggestions] updateSuggestions q='\(q, privacy: .private)'")
        if q.isEmpty {
            searchLog.debug("[Suggestions] empty query — restoring recommendedTerms")
            suggestions = Self.recommendedTerms
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else {
            searchLog.debug("[Suggestions] cancelled before fetch")
            return
        }
        fetchSuggestions(for: q)
    }

    /// Runs the search for `query`. `recordHistory: false` for live results while typing,
    /// so partial queries don't end up in the search history.
    public func search(recordHistory: Bool = true) {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        results = []
        nextPageToken = nil
        searchTask?.cancel()
        searchGeneration += 1
        searchTask = Task { await performSearch(query: trimmed, filter: filter) }
        if recordHistory {
            Task { await recordSearch(trimmed) }
        }
    }

    // MARK: - History management

    /// Loads history from the store into the published `history` property.
    public func loadHistory() async {
        history = await historyStore.all
    }

    /// Saves `query` to history and refreshes the in-memory list.
    private func recordSearch(_ query: String) async {
        await historyStore.add(query)
        history = await historyStore.all
    }

    /// Apply a new filter and re-run the current search immediately.
    public func applyFilter(_ newFilter: SearchFilter) {
        filter = newFilter
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        results = []
        nextPageToken = nil
        searchTask?.cancel()
        searchGeneration += 1
        searchTask = Task { await performSearch(query: query, filter: filter) }
    }

    public func loadMore() {
        guard let token = nextPageToken, !isLoading else { return }
        searchTask = Task { await performSearch(query: query, continuationToken: token, filter: filter) }
    }

    private func performSearch(query: String, continuationToken: String? = nil, filter: SearchFilter = .default) async {
        let generation = searchGeneration
        isLoading = true
        defer { if generation == searchGeneration { isLoading = false } }
        if continuationToken == nil { error = nil }
        do {
            let group = try await retryWithBackoff(label: "SearchVM") {
                try await api.search(query: query, continuationToken: continuationToken, filter: filter)
            }
            guard generation == searchGeneration else { return }
            if continuationToken == nil {
                results = group.videos
            } else {
                results.append(contentsOf: group.videos)
            }
            nextPageToken = group.nextPageToken
        } catch {
            if !Task.isCancelled, generation == searchGeneration { self.error = error }
        }
    }

    private func fetchSuggestions(for query: String) {
        searchLog.debug("[Suggestions] fetching for q='\(query, privacy: .private)'")
        suggestTask?.cancel()
        suggestTask = Task {
            do {
                let s = try await api.fetchSearchSuggestions(query: query)
                guard !Task.isCancelled else {
                    searchLog.debug("[Suggestions] cancelled after fetch")
                    return
                }
                let result = s.isEmpty ? Self.recommendedTerms : s
                searchLog.debug("[Suggestions] showing \(result.count, privacy: .public) suggestions")
                suggestions = result
            } catch {
                searchLog.error("[Suggestions] fetch failed: \(error.localizedDescription, privacy: .public)")
                if !Task.isCancelled { suggestions = Self.recommendedTerms }
            }
        }
    }

    // MARK: - Feed hide handling

    private func observeFeedHideNotifications() {
        hideObserverTasks.append(
            observeNotifications(named: .hideVideoFromFeed, for: self) { owner, note in
                guard let videoId = note.userInfo?["videoId"] as? String else { return }
                owner.results.removeAll { $0.id == videoId }
            })
        hideObserverTasks.append(
            observeNotifications(named: .hideChannelFromFeed, for: self) { owner, note in
                guard let channelId = note.userInfo?["channelId"] as? String else { return }
                owner.results.removeAll { $0.channelId == channelId }
            })
    }
}

// MARK: - ChannelViewModel

@MainActor
@Observable
public final class ChannelViewModel {

    public private(set) var channel: Channel?
    /// The channel's Videos tab, newest first. This is the only list that pages.
    public private(set) var videos: [Video] = []
    /// Shorts from the channel's Home tab. The Videos tab does not list Shorts, so they come
    /// from the Home shelf and are not paged.
    public private(set) var shorts: [Video] = []
    public private(set) var isLoading: Bool = false
    public var error: Error?
    /// Settings → Hide Shorts: `displayedVideos` leaves Shorts out.
    public var hideShorts = false

    /// `videos` as the Videos tab shows them.
    public var displayedVideos: [Video] { hideShorts ? videos.filter { !$0.isShort } : videos }

    private let api: any InnerTubeAPIProtocol
    private var nextPageToken: String?
    private var hideObserverTasks: [Task<Void, Never>] = []

    public init(api: any InnerTubeAPIProtocol) {
        self.api = api
        observeFeedHideNotifications()
    }

    public func load(channelId: String) {
        Task { await loadAsync(channelId: channelId) }
    }

    func loadAsync(channelId: String) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let (ch, home) = try await api.fetchChannel(channelId: channelId)
            channel = ch
            // The Home tab's continuation tokens are per shelf and return no videos, so paging
            // them stopped the list after the first page (#138). Page the Videos tab instead,
            // and keep Home for the header and the Shorts shelf.
            let grid = try? await retryWithBackoff(label: "ChannelVM") {
                try await api.fetchChannelVideos(channelId: ch.id, continuationToken: nil)
            }
            if let grid, !grid.videos.isEmpty {
                videos = grid.videos
                nextPageToken = grid.nextPageToken
                // No card shows, so none would ask for the next page.
                if displayedVideos.isEmpty { try await fetchNextPages(channelId: ch.id) }
            } else {
                // No Videos tab (or the request failed): show what Home has, as before.
                videos = home.videos
                nextPageToken = home.nextPageToken
            }
            var seen = Set<String>()
            shorts = (home.videos + videos).filter { $0.isShort && seen.insert($0.id).inserted }
        } catch {
            self.error = error
        }
    }

    public func loadMore() {
        Task { await loadMoreAsync() }
    }

    /// Called as a card appears: the last card shown asks for the next page. With Hide Shorts
    /// on, that need not be the last video fetched.
    public func loadMoreIfNeeded(lastVideo: Video) {
        guard lastVideo.id == displayedVideos.last?.id else { return }
        loadMore()
    }

    func loadMoreAsync() async {
        guard let id = channel?.id, nextPageToken != nil, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            try await fetchNextPages(channelId: id)
        } catch {
            self.error = error
        }
    }

    /// Fetches the next page, and the one after while a page adds no shown video.
    private func fetchNextPages(channelId: String) async throws {
        var hiddenPages = 0
        while let token = nextPageToken {
            let group = try await retryWithBackoff(label: "ChannelVM") {
                try await api.fetchChannelVideos(channelId: channelId, continuationToken: token)
            }
            let shownBefore = displayedVideos.count
            videos.append(contentsOf: group.videos)
            nextPageToken = group.nextPageToken
            guard displayedVideos.count == shownBefore else { return }
            hiddenPages += 1
            if hiddenPages >= VideoPaging.maxHiddenPagesInARow { return }
        }
    }

    // MARK: - Feed hide handling

    private func observeFeedHideNotifications() {
        hideObserverTasks.append(
            observeNotifications(named: .hideVideoFromFeed, for: self) { owner, note in
                guard let videoId = note.userInfo?["videoId"] as? String else { return }
                owner.videos.removeAll { $0.id == videoId }
                owner.shorts.removeAll { $0.id == videoId }
            })
        hideObserverTasks.append(
            observeNotifications(named: .hideChannelFromFeed, for: self) { owner, note in
                guard let channelId = note.userInfo?["channelId"] as? String else { return }
                owner.videos.removeAll { $0.channelId == channelId }
                owner.shorts.removeAll { $0.channelId == channelId }
            })
    }
}
