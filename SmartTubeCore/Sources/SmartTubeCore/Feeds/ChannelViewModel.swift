import Foundation
import Observation

// MARK: - ChannelViewModel

@MainActor
@Observable
public final class ChannelViewModel {

    public private(set) var channel: Channel?
    /// Shorts from the channel's Home tab. The Videos tab does not list Shorts, so they come
    /// from the Home shelf and are not paged.
    public private(set) var shorts: [Video] = []
    /// The channel loaded and its Home tab lists no Shorts.
    public var hasNoShorts: Bool { list.loadedAt != nil && shorts.isEmpty }
    /// The channel loaded, and its Videos tab has nothing Settings let through.
    public var hasNoVideos: Bool { list.loadedAt != nil && !isLoading && displayedVideos.isEmpty }

    /// The channel's Videos tab, newest first. This is the only list that pages.
    public var videos: [Video] { list.videos }
    /// `videos` as the Videos tab shows them.
    public var displayedVideos: [Video] { list.displayedVideos }
    public var isLoading: Bool { list.loading != nil }
    public var error: Error? {
        get { list.error }
        set { list.error = newValue }
    }
    /// What Settings leave out (`FeedFilter`): `displayedVideos` doesn't show it.
    public var filter: FeedFilter {
        get { list.filter }
        set { list.filter = newValue }
    }

    private let api: any InnerTubeAPIProtocol
    private let list = PagedList(name: "Channel")
    private var hideObserverTasks: [Task<Void, Never>] = []

    public init(api: any InnerTubeAPIProtocol) {
        self.api = api
        hideObserverTasks = observeFeedHides(for: self) { owner, isHidden in owner.shorts.removeAll(where: isHidden) }
    }

    /// The first load, unless one ran or runs already: back from the player, the loaded videos
    /// stay, and with them focus and scroll position.
    public func loadIfNeeded(channelId: String) {
        guard list.loadedAt == nil, !isLoading else { return }
        load(channelId: channelId)
    }

    /// Stops a first load when the page is left.
    public func cancelLoading() {
        list.cancelFirstPage()
    }

    /// The error alert's Retry: a failed next page is fetched again, below the videos that show.
    public func retry() {
        list.retry()
    }

    public func load(channelId: String) {
        list.load { [weak self] token in
            guard let self else { throw CancellationError() }
            guard let token, let channel else { return try await firstPage(of: channelId) }
            return try await videosTab(of: channel, page: token)
        }
    }

    public func loadMore() {
        list.loadNextPage()
    }

    func loadAsync(channelId: String) async {
        load(channelId: channelId)
        await list.task?.value
    }

    func loadMoreAsync() async {
        loadMore()
        await list.task?.value
    }

    /// The Home tab's continuation tokens are per shelf and return no videos, so paging them
    /// stopped the list after the first page (#138). The Videos tab is paged instead, and Home
    /// is there for the header and the Shorts shelf.
    private func firstPage(of channelId: String) async throws -> VideoGroup {
        var (channel, home) = try await api.fetchChannel(channelId: channelId)
        try Task.checkCancellation()
        home.nextPageToken = nil
        home.videos = home.videos.named(after: channel)
        self.channel = channel
        let videosTab = try? await videosTab(of: channel, page: nil)
        try Task.checkCancellation()
        // No Videos tab (or the request failed): what Home has.
        let firstPage = videosTab.flatMap { $0.videos.isEmpty ? nil : $0 } ?? home
        var seen = Set<String>()
        shorts = (home.videos + firstPage.videos).filter { $0.isShort && seen.insert($0.id).inserted }
        return firstPage
    }

    private func videosTab(of channel: Channel, page token: String?) async throws -> VideoGroup {
        var page = try await retryWithBackoff(label: "ChannelVM") {
            try await api.fetchChannelVideos(channelId: channel.id, continuationToken: token)
        }
        page.videos = page.videos.named(after: channel)
        return page
    }
}
