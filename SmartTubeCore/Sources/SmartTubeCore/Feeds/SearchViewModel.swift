import Foundation
import Observation
import os

private let searchLog = Logger(subsystem: appSubsystem, category: "Search")

// MARK: - SearchViewModel

@MainActor
@Observable
public final class SearchViewModel {

    public var query: String = ""
    public var filter: SearchFilter = .default { didSet { updateListFilter() } }
    /// What Settings leave out (`FeedFilter`): `displayedResults` doesn't show it.
    public var feedFilter = FeedFilter() { didSet { updateListFilter() } }
    public var results: [Video] { list.videos }
    /// `results` as the grid shows them.
    public var displayedResults: [Video] { list.displayedVideos }
    /// The channels and playlists among the results (the Type filter can ask for only those).
    public var channels: [Channel] { list.channels }
    public var playlists: [PlaylistInfo] { list.playlists }
    public private(set) var suggestions: [String] = []
    public private(set) var history: [SearchHistoryEntry] = []
    public var isLoading: Bool { list.loading != nil }
    public var error: Error? {
        get { list.error }
        set { list.error = newValue }
    }

    private let api: any InnerTubeAPIProtocol
    private let historyStore: SearchHistoryStore
    private let lookUpAIChannels: AIChannelStore.LookUp
    private let list = PagedList(name: "Search")
    var searchTask: Task<Void, Never>? { list.task }  // internal for tests
    /// What the results shown or loading are for, and when that search started.
    private var searched: StartedSearch?
    /// Submitting a query runs it again moments after the typing debounce did, or the other way
    /// round. A repeat within this window keeps the results; a later one refreshes them.
    private static let repeatWindow: TimeInterval = 5 * 60
    private var suggestTask: Task<Void, Never>?

    private static let recommendedTerms: [String] = [
        "new music", "news today", "cooking recipes", "travel vlog",
        "programming tutorial", "workout", "movie trailer", "lofi hip hop",
        "documentary", "gaming highlights",
    ]

    public init(
        api: any InnerTubeAPIProtocol, historyStore: SearchHistoryStore = .shared,
        lookUpAIChannels: @escaping AIChannelStore.LookUp = AIChannelStore.shared.lookUp
    ) {
        self.api = api
        self.historyStore = historyStore
        self.lookUpAIChannels = lookUpAIChannels
        suggestions = Self.recommendedTerms
        Task { await loadHistory() }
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
        startSearch(trimmed)
    }

    private struct StartedSearch {
        let query: String
        let filter: SearchFilter
        let startedAt: Date
    }

    /// A search that found nothing may run again: the empty page's Try Again asks for it.
    private func repeatsLastSearch(_ query: String) -> Bool {
        guard error == nil, isLoading || !list.isEmpty, let searched,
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
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        startSearch(trimmed)
    }

    public func loadMore() {
        list.loadNextPage()
    }

    private func startSearch(_ query: String) {
        let filter = filter
        searched = StartedSearch(query: query, filter: filter, startedAt: Date())
        list.load { [api, lookUpAIChannels, weak self] token in
            let page = try await retryWithBackoff(label: "SearchVM") {
                try await api.search(query: query, continuationToken: token, filter: filter)
            }
            self?.feedFilter.aiChannels = await lookUpAIChannels(page.videos)
            return page
        }
    }

    /// Picking the Shorts type asks for Shorts, so Hide Shorts doesn't apply to it.
    private func updateListFilter() {
        var shown = feedFilter
        if filter.type == .shorts { shown.hidesShorts = false }
        list.filter = shown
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
}
