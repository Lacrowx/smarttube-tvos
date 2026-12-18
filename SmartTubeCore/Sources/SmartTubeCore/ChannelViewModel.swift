import Foundation
import Observation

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
    /// What Settings leave out (`FeedFilter`): `displayedVideos` doesn't show it.
    public var filter = FeedFilter()

    /// `videos` as the Videos tab shows them.
    public var displayedVideos: [Video] { filter.apply(videos) }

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
            videos = []
            if let grid, !grid.videos.isEmpty {
                videos.appendNew(grid.videos.named(after: ch))
                nextPageToken = grid.nextPageToken
                // No card shows, so none would ask for the next page.
                if displayedVideos.isEmpty { try await fetchNextPages(of: ch) }
            } else {
                // No Videos tab (or the request failed): show what Home has, as before.
                videos.appendNew(home.videos)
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

    /// Called as a card appears: the last card shown asks for the next page. With a filter
    /// on (Hide Shorts), that need not be the last video fetched.
    public func loadMoreIfNeeded(lastVideo: Video) {
        guard lastVideo.id == displayedVideos.last?.id else { return }
        loadMore()
    }

    func loadMoreAsync() async {
        guard let channel, nextPageToken != nil, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            try await fetchNextPages(of: channel)
        } catch {
            self.error = error
        }
    }

    /// Fetches the next page, and the one after while a page adds no shown video.
    private func fetchNextPages(of channel: Channel) async throws {
        var hiddenPages = 0
        while let token = nextPageToken {
            let group = try await retryWithBackoff(label: "ChannelVM") {
                try await api.fetchChannelVideos(channelId: channel.id, continuationToken: token)
            }
            let shownBefore = displayedVideos.count
            videos.appendNew(group.videos.named(after: channel))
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
