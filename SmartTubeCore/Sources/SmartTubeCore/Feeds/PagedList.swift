import Foundation
import Observation

// MARK: - PagedList
//
// The list behind Channel, Library, Playlist and Search: their view models say how a page is
// fetched, this keeps what arrived and decides when the next page is due.
//
// One task at a time. Starting a load cancels the one before it, and everything here runs on the
// main actor, where a replaced task sees after each `await` that it was cancelled: its answer is
// dropped, and only the newest load ends `loading`.

@MainActor
@Observable
final class PagedList {

    enum Loading { case firstPage, nextPage }

    /// Fetches the page `token` stands for, the first one for nil. A closure that uses its view
    /// model holds it weakly: the list keeps the closure for the next pages.
    typealias FetchPage = @MainActor (_ token: String?) async throws -> VideoGroup

    private(set) var videos: [Video] = []
    var channels: [Channel] = []
    private(set) var playlists: [PlaylistInfo] = []
    /// What Settings leave out: `displayedVideos` doesn't show it.
    var filter = FeedFilter()
    var error: Error?
    private(set) var loading: Loading?
    /// When the first page arrived; nil before, and from the start of a load on.
    private(set) var loadedAt: Date?
    private(set) var task: Task<Void, Never>?

    private var nextPageToken: String?
    private var fetchPage: FetchPage?
    /// A first load ended, with a page or an error.
    private var hasEnded = false
    private var observerTasks: [Task<Void, Never>] = []

    private let keepsRepeats: Bool
    private let log: ViewModelLogger

    /// - Parameter keepsRepeats: a playlist can hold a video twice; in the other lists a later
    ///   page repeats what an earlier one had.
    init(name: String, keepsRepeats: Bool = false) {
        self.keepsRepeats = keepsRepeats
        log = ViewModelLogger(category: name)
        observerTasks = observeFeedHides(for: self) { list, isHidden in list.removeVideos(where: isHidden) }
    }

    var displayedVideos: [Video] { filter.apply(videos) }
    var isEmpty: Bool { videos.isEmpty && channels.isEmpty && playlists.isEmpty }
    /// Loading, or not loaded yet (the load starts as the page appears): a spinner, not the
    /// empty state.
    var isAwaitingContent: Bool { loading != nil || !hasEnded }

    // MARK: - Loading

    /// Loads from the first page on. `keepingShown` leaves the old list on screen until the new
    /// one is there.
    func load(keepingShown: Bool = false, _ fetchPage: @escaping FetchPage) {
        self.fetchPage = fetchPage
        if !keepingShown {
            clear()
            loadedAt = nil
        }
        error = nil
        hasEnded = false
        start(.firstPage, token: nil)
    }

    /// Called as the end of the list nears. The grid's last two lines can both ask in one layout
    /// pass, so `loading` is set before the task runs.
    func loadNextPage() {
        guard let nextPageToken, loading == nil else { return }
        start(.nextPage, token: nextPageToken)
    }

    /// Fetches again what failed: the next page when videos already show, else the whole list.
    func retry() {
        error = nil
        if nextPageToken != nil, !isEmpty {
            loadNextPage()
        } else if let fetchPage {
            load(fetchPage)
        }
    }

    /// The page was left. A list that already shows something keeps loading its next page: nothing
    /// would ask for it again.
    func cancelFirstPage() {
        guard loading == .firstPage, loadedAt == nil else { return }
        task?.cancel()
        loading = nil
    }

    private func start(_ kind: Loading, token: String?) {
        task?.cancel()
        loading = kind
        task = Task { await fetchPages(from: token) }
    }

    /// Fetches a page, and the one after while a page adds no card: no new card would appear to
    /// ask for more.
    private func fetchPages(from start: String?) async {
        var token = start
        do {
            for _ in 0..<VideoPaging.maxHiddenPagesInARow {
                guard let fetchPage else { break }
                let page = try await fetchPage(token)
                guard !Task.isCancelled else { return }
                error = nil
                if token == nil {
                    clear()
                    loadedAt = Date()
                }
                let before = pagingGrid
                append(page)
                token = page.nextPageToken
                guard token != nil, pagingGrid == before else { break }
            }
        } catch {
            guard !Task.isCancelled else { return }
            log.error("page \(token ?? "1") failed: \(String(describing: error))")
            self.error = error
        }
        hasEnded = true
        loading = nil
    }

    // MARK: - Content

    /// The grid that asks for the next page and how many cards it has: the last kind of card
    /// shown (search lists channels, then playlists, then videos).
    private enum PagingGrid: Equatable { case videos(Int), playlists(Int), channels(Int), none }

    private var pagingGrid: PagingGrid {
        let videos = displayedVideos.count
        if videos > 0 { return .videos(videos) }
        if !playlists.isEmpty { return .playlists(playlists.count) }
        if !channels.isEmpty { return .channels(channels.count) }
        return .none
    }

    private func append(_ page: VideoGroup) {
        if keepsRepeats { videos += page.videos } else { videos.appendNew(page.videos) }
        channels.appendNew(page.channels)
        playlists.appendNew(page.playlists)
        nextPageToken = page.nextPageToken
    }

    private func clear() {
        videos = []
        channels = []
        playlists = []
        nextPageToken = nil
    }

    func removeVideos(where isRemoved: (Video) -> Bool) {
        videos.removeAll(where: isRemoved)
    }
}
