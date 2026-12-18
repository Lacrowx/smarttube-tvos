import Foundation
import Observation
import os

private let searchLog = Logger(subsystem: appSubsystem, category: "Search")

// MARK: - SearchViewModel

@MainActor
@Observable
public final class SearchViewModel {

    public var query: String = ""
    public var filter: SearchFilter = .default
    public private(set) var results: [Video] = []
    /// What Settings leave out (`FeedFilter`): `displayedResults` doesn't show it.
    public var feedFilter = FeedFilter()
    /// `results` as the grid shows them. Picking the Shorts type asks for Shorts, so Hide Shorts
    /// doesn't apply to it.
    public var displayedResults: [Video] {
        var shown = feedFilter
        if filter.type == .shorts { shown.hidesShorts = false }
        return shown.apply(results)
    }
    /// The channels and playlists among the results (the Type filter can ask for only those).
    public private(set) var channels: [Channel] = []
    public private(set) var playlists: [PlaylistInfo] = []
    public private(set) var suggestions: [String] = []
    public private(set) var history: [SearchHistoryEntry] = []
    public private(set) var isLoading: Bool = false
    public var error: Error?

    private let api: any InnerTubeAPIProtocol
    private let historyStore: SearchHistoryStore
    private var nextPageToken: String?
    private(set) var searchTask: Task<Void, Never>?  // internal for tests
    /// Bumped by every new search: a replaced search may still answer, and must then leave
    /// the results, page token and spinner to the newer one.
    private var searchGeneration = 0
    /// What the results shown or loading are for, and when that search started.
    private var searched: StartedSearch?
    /// Submitting a query runs it again moments after the typing debounce did, or the other way
    /// round. A repeat within this window keeps the results; a later one refreshes them.
    private static let repeatWindow: TimeInterval = 5 * 60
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
            // An answer still on its way would bring back the cleared query's suggestions.
            suggestTask?.cancel()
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
        if recordHistory {
            Task { await recordSearch(trimmed) }
        }
        guard !repeatsLastSearch(trimmed) else { return }
        searched = StartedSearch(query: trimmed, filter: filter, startedAt: Date())
        clearResults()
        searchTask?.cancel()
        searchGeneration += 1
        searchTask = Task { await performSearch(query: trimmed, filter: filter) }
    }

    private struct StartedSearch {
        let query: String
        let filter: SearchFilter
        let startedAt: Date
    }

    /// A search that found nothing may run again: the empty page's Try Again asks for it.
    private func repeatsLastSearch(_ query: String) -> Bool {
        guard error == nil, isLoading || !results.isEmpty || !channels.isEmpty || !playlists.isEmpty, let searched,
            searched.query == query, searched.filter == filter
        else { return false }
        return Date().timeIntervalSince(searched.startedAt) < Self.repeatWindow
    }

    // MARK: - History management

    public func loadHistory() async {
        history = await historyStore.all
    }

    private func recordSearch(_ query: String) async {
        await historyStore.add(query)
        history = await historyStore.all
    }

    public func applyFilter(_ newFilter: SearchFilter) {
        filter = newFilter
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        searched = StartedSearch(query: query.trimmingCharacters(in: .whitespaces), filter: filter, startedAt: Date())
        clearResults()
        searchTask?.cancel()
        searchGeneration += 1
        searchTask = Task { await performSearch(query: query, filter: filter) }
    }

    public func loadMore() {
        guard let token = nextPageToken, !isLoading else { return }
        // Set before the task runs: the grid's last two lines can both ask in one layout pass.
        isLoading = true
        searchTask = Task { await performSearch(query: query, continuationToken: token, filter: filter) }
    }

    private func performSearch(query: String, continuationToken: String? = nil, filter: SearchFilter = .default) async {
        let generation = searchGeneration
        isLoading = true
        defer { if generation == searchGeneration { isLoading = false } }
        if continuationToken == nil { error = nil }
        var token = continuationToken
        var hiddenPages = 0
        do {
            // A page that adds no card to the grid that asks for pages (all repeats, all hidden by
            // Settings, or only cards of a kind shown above it) leaves it nothing new to ask with,
            // so fetch on.
            repeat {
                let page = token
                let group = try await retryWithBackoff(label: "SearchVM") {
                    try await api.search(query: query, continuationToken: page, filter: filter)
                }
                guard generation == searchGeneration else { return }
                if page == nil { clearResults() }
                let pagingBefore = pagingGrid
                results.appendNew(group.videos)
                channels.appendNew(group.channels)
                playlists.appendNew(group.playlists)
                nextPageToken = group.nextPageToken
                guard pagingGrid == pagingBefore else { return }
                hiddenPages += 1
                token = nextPageToken
            } while token != nil && hiddenPages < VideoPaging.maxHiddenPagesInARow && !Task.isCancelled
        } catch {
            if !Task.isCancelled, generation == searchGeneration { self.error = error }
        }
    }

    /// The grid that asks for the next page and how many cards it has: the last kind of result
    /// shown (`TVSearchView` lists channels, then playlists, then videos).
    private enum PagingGrid: Equatable { case videos(Int), playlists(Int), channels(Int), none }

    private var pagingGrid: PagingGrid {
        let videos = displayedResults.count
        if videos > 0 { return .videos(videos) }
        if !playlists.isEmpty { return .playlists(playlists.count) }
        if !channels.isEmpty { return .channels(channels.count) }
        return .none
    }

    private func clearResults() {
        results = []
        channels = []
        playlists = []
        nextPageToken = nil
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
