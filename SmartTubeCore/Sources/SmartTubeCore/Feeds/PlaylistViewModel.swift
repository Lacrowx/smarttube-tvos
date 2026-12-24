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
    public var videos: [Video] { list.videos }
    /// `videos` as the page shows them.
    public var displayedVideos: [Video] { list.displayedVideos }
    public var isLoading: Bool { list.loading != nil }
    /// Loading, or not loaded yet (the load starts as the page appears): a spinner, not the
    /// empty state.
    public var isAwaitingContent: Bool { list.isAwaitingContent }
    public var error: Error? {
        get { list.error }
        set { list.error = newValue }
    }
    /// What Settings leave out (`FeedFilter`): `displayedVideos` doesn't show it.
    public var filter: FeedFilter {
        get { list.filter }
        set { list.filter = newValue }
    }

    private var playlistId: String = ""
    /// The page shows the play queue, which can have changed on every visit.
    private var showsQueue = false
    private let list = PagedList(name: "Playlist", keepsRepeats: true)
    var fetchTask: Task<Void, Never>? { list.task }  // internal for tests
    private let api: any InnerTubeAPIProtocol
    private let queueLoader: any QueuedPlaylistLoader
    private var watchLaterObserver: Task<Void, Never>?
    private var movedVideosObserver: Task<Void, Never>?

    public init(
        api: any InnerTubeAPIProtocol,
        queueLoader: any QueuedPlaylistLoader = CurrentQueuePlaylistLoader()
    ) {
        self.api = api
        self.queueLoader = queueLoader
        observeWatchLater()
        observeMovedVideos()
    }

    /// Back on the page the list stays, and so does a next page still loading; the queue is read
    /// again, and the old one shows until then.
    public func load(playlistId: String, refresh: Bool = false) {
        let isBack = !refresh && self.playlistId == playlistId && !videos.isEmpty
        guard !isBack || showsQueue else { return }
        self.playlistId = playlistId
        list.load(keepingShown: isBack) { [weak self] token in
            guard let self else { throw CancellationError() }
            return try await fetchPage(of: playlistId, token: token)
        }
    }

    /// The error alert's Retry: clears the error and fetches again. When videos already show,
    /// the page that failed was a later one, so that page is fetched.
    public func retry(playlistId: String) {
        guard playlistId == self.playlistId else { return load(playlistId: playlistId) }
        list.retry()
    }

    public func loadMore() {
        list.loadNextPage()
    }

    /// Stops a first load when the page is left (a long Watch Later is many requests).
    public func cancelLoading() {
        list.cancelFirstPage()
    }

    // MARK: - Fetching

    /// Watch Later shows the videos added last first. YouTube lists it in the order they were
    /// added and a page at a time, so the newest are on the last page: the whole list is
    /// fetched before any of it shows.
    nonisolated static func showsNewestFirst(_ playlistId: String) -> Bool {
        playlistId == PlaylistInfo.watchLaterID
    }

    /// Only stops a continuation that never ends: Watch Later holds 5,000 videos at most, and
    /// stopping short would drop its newest videos, the ones this order is for.
    nonisolated static let wholeListPageLimit = 1_000

    private func fetchPage(of playlistId: String, token: String?) async throws -> VideoGroup {
        if token == nil {
            let queued = await queueLoader.loadQueuedVideos(for: playlistId)
            try Task.checkCancellation()
            showsQueue = queued != nil
            if let queued { return VideoGroup(videos: queued) }
        }
        var page = try await requestPage(of: playlistId, token: token)
        if Self.showsNewestFirst(playlistId) {
            page = try await Self.newestFirst(page) { try await requestPage(of: playlistId, token: $0) }
        }
        // The last index, not the count, so a hidden video can't make two entries share one (a
        // playlist can hold a video twice, and the page tells entries apart by index).
        let offset = token == nil ? 0 : (videos.last?.playlistIndex).map { $0 + 1 } ?? 0
        // Tagged with the playlist and the position, so the player can go to the next and the
        // previous one.
        page.videos = page.videos.enumerated().map { index, video in
            var tagged = video
            tagged.playlistId = playlistId
            tagged.playlistIndex = offset + index
            return tagged
        }
        return page
    }

    private func requestPage(of playlistId: String, token: String?) async throws -> VideoGroup {
        playlistLog.notice("fetchPlaylistVideos id=\(playlistId) page=\(token ?? "first")")
        return try await retryWithBackoff(label: "PlaylistVM") {
            try await api.fetchPlaylistVideos(playlistId: playlistId, continuationToken: token)
        }
    }

    /// The whole list from `firstPage` on, reversed. `requestPage` fetches a later page.
    nonisolated(nonsending) static func newestFirst(
        _ firstPage: VideoGroup, requestPage: (String) async throws -> VideoGroup
    ) async throws -> VideoGroup {
        var list = firstPage
        var seenTokens = Set<String>()
        while let token = list.nextPageToken {
            try Task.checkCancellation()
            // A token that comes round again, or far too many pages: YouTube is looping.
            guard seenTokens.insert(token).inserted, seenTokens.count < wholeListPageLimit else {
                playlistLog.error("fetchPlaylistVideos: stopped at \(seenTokens.count) pages, list may be cut")
                break
            }
            let next = try await requestPage(token)
            list.videos += next.videos
            list.nextPageToken = next.nextPageToken
        }
        list.videos.reverse()
        list.nextPageToken = nil
        return list
    }

    /// #157: a video removed from Watch Later leaves the open Watch Later playlist.
    private func observeWatchLater() {
        watchLaterObserver = observeNotifications(named: .watchLaterDidChange, for: self) { owner, note in
            guard Self.showsNewestFirst(owner.playlistId), note.userInfo?["added"] as? Bool == false,
                let videoId = note.userInfo?["videoId"] as? String
            else { return }
            owner.list.removeVideos { $0.id == videoId }
        }
    }

    /// By its entry token: a playlist can hold a video twice.
    private func observeMovedVideos() {
        movedVideosObserver = observeNotifications(named: .playlistEntryDidLeave, for: self) { owner, note in
            guard note.userInfo?["playlistId"] as? String == owner.playlistId,
                let entryToken = note.userInfo?["entryToken"] as? String
            else { return }
            owner.list.removeVideos { $0.setVideoId == entryToken }
        }
    }
}
