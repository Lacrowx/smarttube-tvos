import Foundation
import Observation
import os

private let playlistLog = ViewModelLogger(category: "Playlist")

// MARK: - QueuedPlaylistLoader
//
// Seam that decouples PlaylistViewModel from CurrentQueueStore's concrete type.
// The default adapter (`CurrentQueuePlaylistLoader`) delegates to the store;
// tests inject a mock that returns controlled video arrays.

public protocol QueuedPlaylistLoader: Sendable {
    /// Returns the current play-queue videos tagged with playlist metadata,
    /// or `nil` if the given playlist ID is not the play queue.
    func loadQueuedVideos(for playlistId: String) async -> [Video]?
}

public struct CurrentQueuePlaylistLoader: QueuedPlaylistLoader {
    public init() {}
    public func loadQueuedVideos(for playlistId: String) async -> [Video]? {
        guard playlistId == CurrentQueueStore.playlistID else { return nil }
        let videos = await CurrentQueueStore.shared.videos
        return videos.enumerated().map { index, v in
            var copy = v
            copy.playlistId = CurrentQueueStore.playlistID
            copy.playlistIndex = index
            return copy
        }
    }
}

// MARK: - PlaylistViewModel

@MainActor
@Observable
public final class PlaylistViewModel {
    public private(set) var videos: [Video] = []
    public private(set) var isLoading = false
    private var hasLoaded = false
    /// Loading, or not loaded yet (the load starts as the page appears): a spinner, not the
    /// empty state.
    public var isAwaitingContent: Bool { isLoading || (!hasLoaded && error == nil) }
    public var error: Error?
    /// What Settings leave out (`FeedFilter`): `displayedVideos` doesn't show it.
    public var filter = FeedFilter()

    /// `videos` as the page shows them.
    public var displayedVideos: [Video] { filter.apply(videos) }

    private var playlistId: String = ""
    private var nextPageToken: String?
    private var generation = 0
    private(set) var fetchTask: Task<Void, Never>?  // internal for tests
    private let api: any InnerTubeAPIProtocol
    private let queueLoader: any QueuedPlaylistLoader
    private var hideObserverTasks: [Task<Void, Never>] = []

    public init(
        api: any InnerTubeAPIProtocol,
        queueLoader: any QueuedPlaylistLoader = CurrentQueuePlaylistLoader()
    ) {
        self.api = api
        self.queueLoader = queueLoader
        observeFeedHideNotifications()
    }

    public func load(playlistId: String, refresh: Bool = false) {
        // ── Queue short-circuit ────────────────────────────────────────────────
        // Delegates to `queueLoader` so this ViewModel is not coupled to
        // CurrentQueueStore's concrete type or magic playlist ID.
        // Back on the page: the list stays, and so does a next page still loading.
        if !refresh, self.playlistId == playlistId, !videos.isEmpty { return }
        fetchTask?.cancel()
        startLoading {
            if let queuedVideos = await self.queueLoader.loadQueuedVideos(for: playlistId) {
                self.videos = queuedVideos
                self.hasLoaded = true
                return
            }
            // ── Existing API path ──────────────────────────────────────────────────
            if refresh || self.playlistId != playlistId {
                self.playlistId = playlistId
                self.videos = []
                self.nextPageToken = nil
                self.hasLoaded = false
            }
            await self.fetch()
        }
    }

    /// The error alert's Retry: clears the error and fetches again. When videos already show,
    /// the page that failed was a later one, so that page is fetched.
    public func retry(playlistId: String) {
        error = nil
        guard playlistId == self.playlistId, !videos.isEmpty, nextPageToken != nil else {
            load(playlistId: playlistId, refresh: true)
            return
        }
        startLoading { await self.fetch() }
    }

    /// Called as a card appears: the last card shown asks for the next page. With a filter
    /// on (Hide Shorts), that need not be the last video fetched.
    public func loadMoreIfNeeded(lastVideo: Video) {
        guard let last = displayedVideos.last, last.id == lastVideo.id,
            nextPageToken != nil, !isLoading
        else { return }
        startLoading { await self.fetch() }
    }

    /// Runs `work` as the newest load, the only one that may end `isLoading`: one it replaced can
    /// finish later. `isLoading` is set before the task runs, since the grid's last two lines can
    /// both ask for the next page in one layout pass.
    private func startLoading(_ work: @escaping @MainActor () async -> Void) {
        generation += 1
        let generation = generation
        isLoading = true
        fetchTask = Task {
            await work()
            if generation == self.generation { isLoading = false }
        }
    }

    /// Watch Later shows the videos added last first. YouTube lists it in the order they were
    /// added and a page at a time, so the newest are on the last page: the whole list is
    /// fetched before any of it shows.
    static func showsNewestFirst(_ playlistId: String) -> Bool {
        playlistId == HomeFeedComposer.watchLaterPlaylistID
    }

    /// Only stops a continuation that never ends: Watch Later holds 5,000 videos at most, and
    /// stopping short would drop its newest videos, the ones this order is for.
    static let wholeListPageLimit = 1_000

    /// Stops a first load when the page is left (a long Watch Later is many requests). A page
    /// that already shows videos keeps loading its next one: nothing would ask for it again.
    public func cancelLoading() {
        if videos.isEmpty { fetchTask?.cancel() }
    }

    private func fetchPage(_ token: String?) async throws -> VideoGroup {
        playlistLog.notice("fetchPlaylistVideos id=\(self.playlistId) page=\(token ?? "first")")
        return try await retryWithBackoff(label: "PlaylistVM") {
            try await api.fetchPlaylistVideos(playlistId: self.playlistId, continuationToken: token)
        }
    }

    /// Fetches the next page, and the one after while a page adds no shown video (no card
    /// would appear to ask for more).
    private func fetch() async {
        defer { if !Task.isCancelled { hasLoaded = true } }
        do {
            var hiddenPages = 0
            repeat {
                let shownBefore = displayedVideos.count
                try await fetchNextPage()
                guard !Task.isCancelled, displayedVideos.count == shownBefore else { return }
                hiddenPages += 1
            } while nextPageToken != nil && hiddenPages < VideoPaging.maxHiddenPagesInARow
        } catch {
            if !Task.isCancelled {
                playlistLog.error("fetchPlaylistVideos error: \(String(describing: error))")
                self.error = error
            }
        }
    }

    private func fetchNextPage() async throws {
        var group = try await fetchPage(nextPageToken)
        if Self.showsNewestFirst(playlistId) {
            var seenTokens = Set<String>()
            while let token = group.nextPageToken, !Task.isCancelled {
                // A token that comes round again, or far too many pages: YouTube is looping.
                guard seenTokens.insert(token).inserted, seenTokens.count < Self.wholeListPageLimit else {
                    playlistLog.error("fetchPlaylistVideos: stopped at \(seenTokens.count) pages, list may be cut")
                    break
                }
                let next = try await fetchPage(token)
                group.videos += next.videos
                group.nextPageToken = next.nextPageToken
            }
            group.videos.reverse()
            group.nextPageToken = nil
        }
        if !Task.isCancelled {
            // Tag each video with the playlistId and its position so the player
            // can navigate next/prev in the correct order. The offset accounts for
            // previously-loaded pages so indices are monotonically increasing; it follows the
            // last index, not the count, so a hidden video can't make two entries share one
            // (a playlist can hold a video twice, and the page tells entries apart by index).
            let offset = (videos.last?.playlistIndex).map { $0 + 1 } ?? 0
            let tagged = group.videos.enumerated().map { (idx, v) -> Video in
                var copy = v
                copy.playlistId = playlistId
                copy.playlistIndex = offset + idx
                return copy
            }
            videos.append(contentsOf: tagged)
            nextPageToken = group.nextPageToken
            playlistLog.notice("fetchPlaylistVideos → \(tagged.count) videos (total \(self.videos.count))")
        }
    }

    // MARK: - Feed hide handling

    private func observeFeedHideNotifications() {
        hideObserverTasks.append(
            observeNotifications(named: .hideVideoFromFeed, for: self) { owner, note in
                guard let videoId = note.userInfo?["videoId"] as? String else { return }
                owner.videos.removeAll { $0.id == videoId }
            })
        hideObserverTasks.append(
            // #157: a video removed from Watch Later leaves the open Watch Later playlist.
            observeNotifications(named: .watchLaterDidChange, for: self) { owner, note in
                guard owner.playlistId == "WL", note.userInfo?["added"] as? Bool == false,
                    let videoId = note.userInfo?["videoId"] as? String
                else { return }
                owner.videos.removeAll { $0.id == videoId }
            })
        hideObserverTasks.append(
            observeNotifications(named: .hideChannelFromFeed, for: self) { owner, note in
                guard let channelId = note.userInfo?["channelId"] as? String else { return }
                owner.videos.removeAll { $0.channelId == channelId }
            })
    }
}
