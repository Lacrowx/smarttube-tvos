import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - PagedListTests
//
// The paging rules of Channel, Library, Playlist and Search. What is special to one of them is
// tested with its view model.

@Suite("PagedList")
@MainActor
struct PagedListTests {

    private struct Failure: Error {}

    /// Answers requests from `pages` ("" is the first page) and notes them. With a `gate` each
    /// one waits there.
    @MainActor
    private final class Pages {
        var pages: [String: VideoGroup] = [:]
        var error: Error?
        var gate: Gate?
        private(set) var requests: [String] = []

        func fetch(_ token: String?) async throws -> VideoGroup {
            requests.append(token ?? "")
            await gate?.wait()
            if let error { throw error }
            return pages[token ?? ""] ?? VideoGroup()
        }
    }

    private func video(_ id: String, short: Bool = false, channel: String? = nil) -> Video {
        Video(id: id, title: id, channelTitle: "c", channelId: channel, isShort: short)
    }

    private func page(_ ids: [String], next: String? = nil) -> VideoGroup {
        VideoGroup(videos: ids.map { video($0, short: $0.hasPrefix("short")) }, nextPageToken: next)
    }

    private func loaded(
        _ pages: Pages, filter: FeedFilter = FeedFilter(), keepsRepeats: Bool = false
    ) async -> PagedList {
        let list = PagedList(name: "Test", keepsRepeats: keepsRepeats)
        list.filter = filter
        list.load(pages.fetch)
        await list.task?.value
        return list
    }

    // MARK: First page

    @Test("the first load counts as loading the first page, and awaits content until it ends")
    func firstLoad() async {
        let pages = Pages()
        pages.pages = ["": page(["a"])]
        let list = PagedList(name: "Test")
        #expect(list.isAwaitingContent, "not loaded yet")

        list.load(pages.fetch)
        #expect(list.loading == .firstPage)
        await list.task?.value

        #expect(list.videos.map(\.id) == ["a"])
        #expect(list.loading == nil)
        #expect(list.loadedAt != nil)
        #expect(!list.isAwaitingContent)
    }

    @Test("a failed first load shows its error instead of waiting on")
    func firstLoadFails() async {
        let pages = Pages()
        pages.error = Failure()
        let list = await loaded(pages)

        #expect(list.error is Failure)
        #expect(list.loadedAt == nil)
        #expect(!list.isAwaitingContent)
        list.error = nil
        #expect(!list.isAwaitingContent, "dismissed: the empty page, not a spinner without a load")
    }

    @Test("a replaced load neither shows its answer nor its error, nor ends the newer load's spinner")
    func replacedLoad() async {
        let old = Pages()
        old.pages = ["": page(["old"], next: "old-2")]
        let failing = Pages()
        failing.error = Failure()
        let new = Pages()
        new.pages = ["": page(["new"])]
        let gates = [Gate(), Gate(), Gate()]
        let list = PagedList(name: "Test")
        var replaced: [Task<Void, Never>?] = []
        for (pages, gate) in zip([old, failing, new], gates) {
            pages.gate = gate
            list.load(pages.fetch)
            replaced.append(list.task)
            await waitForTasks { gate.waiting == 1 }
        }

        gates[0].release(0)
        gates[1].release(0)
        await replaced[0]?.value
        await replaced[1]?.value
        #expect(list.isEmpty)
        #expect(list.error == nil)
        #expect(list.loading == .firstPage)

        gates[2].release(0)
        await list.task?.value
        #expect(list.videos.map(\.id) == ["new"])
        list.loadNextPage()
        #expect(list.loading == nil, "the old load's token is not kept")
    }

    @Test("a reload empties the list at once, or keeps it until the new page is there")
    func reload() async {
        let pages = Pages()
        pages.pages = ["": page(["a"], next: "2")]
        let list = await loaded(pages)

        pages.pages = ["": page(["b"])]
        list.load(keepingShown: true, pages.fetch)
        #expect(list.videos.map(\.id) == ["a"])
        await list.task?.value
        #expect(list.videos.map(\.id) == ["b"])

        list.load(pages.fetch)
        #expect(list.videos.isEmpty)
        #expect(list.loadedAt == nil)
        await list.task?.value
        #expect(list.videos.map(\.id) == ["b"])
    }

    @Test("leaving the page cancels a first load, which the next visit starts again")
    func cancelFirstPage() async {
        let pages = Pages()
        pages.pages = ["": page(["a"])]
        let gate = Gate()
        pages.gate = gate
        let list = PagedList(name: "Test")
        list.load(pages.fetch)
        let left = list.task
        await waitForTasks { gate.waiting == 1 }

        list.cancelFirstPage()
        #expect(list.loading == nil)
        #expect(list.isAwaitingContent)
        gate.release(0)
        await left?.value

        #expect(list.videos.isEmpty)
        #expect(list.isAwaitingContent)
        #expect(list.error == nil)
    }

    @Test("leaving the page lets a next page finish")
    func cancelKeepsNextPage() async {
        let pages = Pages()
        pages.pages = ["": page(["a"], next: "2"), "2": page(["b"])]
        let list = await loaded(pages)

        list.loadNextPage()
        list.cancelFirstPage()
        await list.task?.value

        #expect(list.videos.map(\.id) == ["a", "b"])
    }

    // MARK: Next pages

    @Test("two calls in one layout pass fetch the next page once; the last page ends the list")
    func nextPage() async {
        let pages = Pages()
        pages.pages = ["": page(["a"], next: "2"), "2": page(["b"])]
        let list = await loaded(pages)

        list.loadNextPage()
        #expect(list.loading == .nextPage)
        list.loadNextPage()
        await list.task?.value
        list.loadNextPage()
        await list.task?.value

        #expect(list.videos.map(\.id) == ["a", "b"])
        #expect(pages.requests == ["", "2"])
    }

    @Test("a failed next page keeps the list, and Retry fetches that page")
    func retryNextPage() async {
        let pages = Pages()
        pages.pages = ["": page(["a"], next: "2"), "2": page(["b"])]
        let list = await loaded(pages)
        pages.error = Failure()
        list.loadNextPage()
        await list.task?.value
        #expect(list.error is Failure)
        #expect(list.videos.map(\.id) == ["a"])

        pages.error = nil
        list.retry()
        #expect(list.error == nil)
        await list.task?.value

        #expect(list.videos.map(\.id) == ["a", "b"])
        #expect(pages.requests == ["", "2", "2"])
    }

    @Test("a next page that arrives after a failed try takes the error away")
    func nextPageAfterFailure() async {
        let pages = Pages()
        pages.pages = ["": page(["a"], next: "2"), "2": page(["b"])]
        let list = await loaded(pages)
        pages.error = Failure()
        list.loadNextPage()
        await list.task?.value
        #expect(list.error is Failure)

        pages.error = nil
        list.loadNextPage()
        await list.task?.value

        #expect(list.videos.map(\.id) == ["a", "b"])
        #expect(list.error == nil)
    }

    @Test("Retry after a failed first load loads the list")
    func retryFirstPage() async {
        let pages = Pages()
        pages.pages = ["": page(["a"])]
        pages.error = Failure()
        let list = await loaded(pages)

        pages.error = nil
        list.retry()
        await list.task?.value

        #expect(list.videos.map(\.id) == ["a"])
        #expect(list.error == nil)
    }

    // MARK: Pages that add no card

    @Test("a page that is hidden or repeats what is there fetches on, also as the first one")
    func fetchesOn() async {
        let pages = Pages()
        pages.pages = [
            "": page(["short1"], next: "2"), "2": page(["a"], next: "3"),
            "3": page(["short2"], next: "4"), "4": page(["a"], next: "5"), "5": page(["b"], next: "6"),
        ]
        let list = await loaded(pages, filter: FeedFilter(hidesShorts: true))
        #expect(list.displayedVideos.map(\.id) == ["a"])
        #expect(pages.requests == ["", "2"])

        list.loadNextPage()
        await list.task?.value

        #expect(list.displayedVideos.map(\.id) == ["a", "b"])
        #expect(pages.requests == ["", "2", "3", "4", "5"])
    }

    @Test("five such pages in a row end the load; the next call goes on from there")
    func fetchesOnFiveTimes() async {
        let pages = Pages()
        pages.pages = ["": page(["a"], next: "more"), "more": page(["a"], next: "more")]
        let list = await loaded(pages)

        list.loadNextPage()
        await list.task?.value

        #expect(pages.requests.count == 1 + 5)
        #expect(list.loading == nil)
        list.loadNextPage()
        #expect(list.loading == .nextPage)
        await list.task?.value
    }

    @Test("channels and playlists ask for the next page until a video shows")
    func pagingGrids() async {
        let pages = Pages()
        var channels = VideoGroup(nextPageToken: "2")
        channels.channels = [Channel(id: "UC1", title: "1")]
        var playlists = VideoGroup(nextPageToken: "3")
        playlists.playlists = [PlaylistInfo(id: "PL1", title: "1")]
        var withVideo = page(["a"], next: "4")
        withVideo.channels = channels.channels
        pages.pages = ["": channels, "2": playlists, "3": withVideo, "4": playlists, "5": page(["b"])]
        pages.pages["4"]?.nextPageToken = "5"
        let list = await loaded(pages)

        for _ in 0..<2 {
            list.loadNextPage()
            await list.task?.value
        }
        #expect(pages.requests == ["", "2", "3"])
        #expect(list.channels.map(\.id) == ["UC1"])
        #expect(list.playlists.map(\.id) == ["PL1"])

        list.loadNextPage()
        await list.task?.value
        #expect(pages.requests == ["", "2", "3", "4", "5"], "a playlist above the videos asks for nothing")
    }

    // MARK: Content

    @Test("a video that comes again is left out, but a playlist keeps it")
    func repeats() async {
        let pages = Pages()
        pages.pages = ["": page(["a", "b", "a"])]
        #expect(await loaded(pages).videos.map(\.id) == ["a", "b"])
        #expect(await loaded(pages, keepsRepeats: true).videos.map(\.id) == ["a", "b", "a"])
    }

    @Test("Not Interested and Don't Recommend Channel take videos off the list")
    func hides() async {
        let (hidden, kept, channel) = ("hide-\(UUID())", "keep-\(UUID())", "UC-\(UUID())")
        let pages = Pages()
        pages.pages = [
            "": VideoGroup(videos: [video(hidden), video(kept), video("of-channel", channel: channel)])
        ]
        let list = await loaded(pages)

        // Posted until they arrive: the list's observers may not listen yet.
        await waitForTasks {
            if list.videos.count == 1 { return true }
            let center = NotificationCenter.default
            center.post(name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": hidden])
            center.post(name: .hideChannelFromFeed, object: nil, userInfo: ["channelId": channel])
            return false
        }

        #expect(list.videos.map(\.id) == [kept])
    }

    // MARK: Its owners

    @Test("a screen that closes releases its view model, though the list keeps its way to fetch")
    func ownersAreReleased() async {
        let mock = MockInnerTubeAPI()
        let store = SearchHistoryStore(suiteName: scratchSuiteName("test"))

        await expectReleased {
            ChannelViewModel(api: mock)
        } load: {
            await $0.loadAsync(channelId: "UC1")
        }
        await expectReleased {
            LibraryViewModel(api: mock)
        } load: {
            $0.reload()
            await $0.loadTask?.value
        }
        await expectReleased {
            PlaylistViewModel(api: mock)
        } load: {
            $0.load(playlistId: "PL1")
            await $0.fetchTask?.value
        }
        await expectReleased {
            SearchViewModel(api: mock, historyStore: store)
        } load: {
            $0.query = "q"
            $0.search(recordHistory: false)
            await $0.searchTask?.value
        }
    }

    private func expectReleased<Owner: AnyObject>(
        _ make: () -> Owner, load: (Owner) async -> Void, sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        weak var released: Owner?
        do {
            let owner = make()
            released = owner
            await load(owner)
        }
        // A task it started can still hold it for a moment.
        await waitForTasks(sourceLocation: sourceLocation) { released == nil }
    }
}
