import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - HideShortsPagingTests
//
// With Hide Shorts on, Channel and Playlist page on from the last card *shown*, and fetch on by
// themselves when a whole page is hidden (no new card would appear to ask for more).

@Suite("Hide Shorts paging")
@MainActor
struct HideShortsPagingTests {

    private func video(_ id: String, short: Bool = false) -> Video {
        Video(id: id, title: id, channelTitle: "c", isShort: short)
    }

    private func group(_ videos: [Video], next: String? = nil) -> VideoGroup {
        VideoGroup(title: "Page", videos: videos, nextPageToken: next)
    }

    private func settle(until condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { await Task.yield() }
    }

    private func requests(_ mock: MockInnerTubeAPI, _ method: String) -> [String] {
        mock.calls.filter { $0.method == method }.compactMap(\.args.last)
    }

    // MARK: Channel

    private func channelMock(firstPage: VideoGroup) -> MockInnerTubeAPI {
        let mock = MockInnerTubeAPI()
        mock.channelResult = (Channel(id: "UCc", title: "C"), VideoGroup(title: "Home", videos: []))
        mock.channelVideosResult = firstPage
        return mock
    }

    @Test("Channel: the last shown video asks for the next page when a Short ends the list")
    func channelPagesFromLastShown() async {
        let mock = channelMock(firstPage: group([video("v1"), video("s1", short: true)], next: "p2"))
        mock.channelVideosPagesByToken = ["p2": group([video("v2")])]
        let vm = ChannelViewModel(api: mock)
        vm.filter = FeedFilter(hidesShorts: true)
        await vm.loadAsync(channelId: "UCc")
        #expect(vm.displayedVideos.map(\.id) == ["v1"])

        vm.loadMoreIfNeeded(lastVideo: video("v1"))
        await settle { vm.displayedVideos.count == 2 }

        #expect(vm.displayedVideos.map(\.id) == ["v1", "v2"])
        #expect(requests(mock, "fetchChannelVideos") == ["nil", "p2"])
    }

    @Test("Channel: a page of nothing but Shorts fetches on to the next one")
    func channelSkipsHiddenPage() async {
        let mock = channelMock(firstPage: group([video("v1")], next: "p2"))
        mock.channelVideosPagesByToken = [
            "p2": group([video("s1", short: true), video("s2", short: true)], next: "p3"),
            "p3": group([video("v3")], next: "p4"),
        ]
        let vm = ChannelViewModel(api: mock)
        vm.filter = FeedFilter(hidesShorts: true)
        await vm.loadAsync(channelId: "UCc")

        await vm.loadMoreAsync()

        #expect(vm.displayedVideos.map(\.id) == ["v1", "v3"])
        #expect(requests(mock, "fetchChannelVideos") == ["nil", "p2", "p3"])
    }

    @Test("Channel: a first page of nothing but Shorts fetches on")
    func channelSkipsHiddenFirstPage() async {
        let mock = channelMock(firstPage: group([video("s1", short: true)], next: "p2"))
        mock.channelVideosPagesByToken = ["p2": group([video("v2")])]
        let vm = ChannelViewModel(api: mock)
        vm.filter = FeedFilter(hidesShorts: true)
        await vm.loadAsync(channelId: "UCc")

        #expect(vm.displayedVideos.map(\.id) == ["v2"])
    }

    // MARK: Playlist

    @Test("Playlist: the last shown video asks for the next page when a Short ends the list")
    func playlistPagesFromLastShown() async {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = group([video("v1"), video("s1", short: true)], next: "p2")
        mock.playlistPagesByToken = ["p2": group([video("v2")])]
        let vm = PlaylistViewModel(api: mock)
        vm.filter = FeedFilter(hidesShorts: true)
        vm.load(playlistId: "PL1")
        await settle { !vm.videos.isEmpty && !vm.isLoading }

        vm.loadMoreIfNeeded(lastVideo: vm.displayedVideos[0])
        await settle { vm.displayedVideos.count == 2 }

        #expect(vm.displayedVideos.map(\.id) == ["v1", "v2"])
        #expect(requests(mock, "fetchPlaylistVideos") == ["nil", "p2"])
    }

    @Test("Playlist: pages of nothing but Shorts fetch on, at most five in a row")
    func playlistSkipsHiddenPages() async {
        let mock = MockInnerTubeAPI()
        // Every page is Shorts only and points to another: paging stops after the limit.
        mock.playlistVideosResult = group([video("s0", short: true)], next: "loop")
        mock.playlistPagesByToken = ["loop": group([video("s1", short: true)], next: "loop")]
        let vm = PlaylistViewModel(api: mock)
        vm.filter = FeedFilter(hidesShorts: true)
        vm.load(playlistId: "PL1")
        await settle { vm.videos.count == VideoPaging.maxHiddenPagesInARow && !vm.isLoading }
        await settle { false }

        #expect(requests(mock, "fetchPlaylistVideos").count == VideoPaging.maxHiddenPagesInARow)
        #expect(vm.displayedVideos.isEmpty)
    }

    @Test("Playlist: without Hide Shorts a Short is a card and pages as before")
    func playlistShowsShortsWhenNotHidden() async {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = group([video("s0", short: true)], next: "p2")
        mock.playlistPagesByToken = ["p2": group([video("v2")])]
        let vm = PlaylistViewModel(api: mock)
        vm.load(playlistId: "PL1")
        await settle { !vm.videos.isEmpty && !vm.isLoading }

        #expect(vm.displayedVideos.map(\.id) == ["s0"])
        #expect(requests(mock, "fetchPlaylistVideos") == ["nil"])
    }
}
