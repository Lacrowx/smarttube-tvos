import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - TVHomeOwnRowsTests
//
// The rows the viewer added to Home: a channel, a playlist, a topic.

@Suite("tvOS Home: the viewer's own rows")
@MainActor
struct TVHomeOwnRowsTests {

    private let channel = HomeRowSource.channel(id: "UC1", title: "One")
    private let playlist = HomeRowSource.playlist(id: "PL1", title: "Mix")
    private let topic = HomeRowSource.topic("Cooking", order: .newest)

    private func video(_ id: String, short: Bool = false, daysOld: Double? = nil) -> Video {
        Video(
            id: id, title: id, channelTitle: "", publishedAt: daysOld.map { Date(timeIntervalSinceNow: -$0 * 86_400) },
            isShort: short)
    }

    private func mock() -> MockInnerTubeAPI {
        let mock = MockInnerTubeAPI()
        mock.homeRowsResult = [VideoGroup(videos: (1...8).map { video("r\($0)") })]
        mock.channelVideosResult = VideoGroup(videos: [video("c1"), video("c2")])
        mock.playlistVideosResult = VideoGroup(videos: [video("p1"), video("p2"), video("p1")])
        mock.searchResult = VideoGroup(
            videos: [video("old", daysOld: 9), video("new", daysOld: 1)], nextPageToken: "page2")
        mock.searchPagesByToken = ["page2": VideoGroup(videos: [video("new"), video("t3")])]
        return mock
    }

    private func layout(_ own: HomeRowSource...) -> HomeLayout {
        var layout = HomeLayout()
        own.forEach { layout.add($0) }
        return layout
    }

    private func ids(of source: HomeRowSource, in vm: TVHomeFeedViewModel) -> [String]? {
        vm.feed.rows.first { $0.source == source }?.videos.map(\.id)
    }

    @Test("Each own row shows its videos: the channel's named after it, the topic's newest first")
    func loadsOwnRows() async {
        let vm = TVHomeFeedViewModel(
            api: mock(), layout: layout(channel, playlist, topic), localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { vm.feed.rows.count == 4 }

        #expect(vm.feed.rows.map(\.source) == [channel, playlist, topic, .builtIn(.recommended)])
        #expect(ids(of: channel, in: vm) == ["c1", "c2"])
        #expect(vm.feed.rows[0].videos.map(\.channelTitle) == ["One", "One"])
        #expect(ids(of: playlist, in: vm) == ["p1", "p2"])
        #expect(ids(of: topic, in: vm) == ["new", "old"])
    }

    @Test("A video moved out of the playlist, or taken out of Watch Later, leaves its row")
    func playlistChanges() async {
        let mock = mock()
        let moved = HomeRowSource.playlist(id: "PL-own-row-move", title: "Moved")
        let watchLater = HomeRowSource.playlist(id: PlaylistInfo.watchLaterID, title: "Watch Later")
        mock.playlistVideosResult = VideoGroup(
            videos: ["own-row-1", "own-row-2"].map {
                var entry = video($0)
                entry.setVideoId = "entry-\($0)"
                return entry
            })
        let vm = TVHomeFeedViewModel(api: mock, layout: layout(moved, watchLater), localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { ids(of: moved, in: vm) != nil && ids(of: watchLater, in: vm) != nil }

        NotificationCenter.default.post(
            name: .playlistEntryDidLeave, object: nil,
            userInfo: ["playlistId": "PL-own-row-move", "entryToken": "entry-own-row-1"])
        NotificationCenter.default.post(
            name: .watchLaterDidChange, object: nil, userInfo: ["videoId": "own-row-1", "added": false])
        await waitForTasks { ids(of: moved, in: vm)?.count == 1 && ids(of: watchLater, in: vm)?.count == 1 }

        #expect(ids(of: moved, in: vm) == ["own-row-2"])
        #expect(ids(of: watchLater, in: vm) == ["own-row-2"])
    }

    @Test("A row added later is fetched then, alone; one that is off isn't fetched")
    func addedLater() async {
        let mock = mock()
        var off = layout(playlist)
        off.setOn(false, for: playlist)
        let vm = TVHomeFeedViewModel(api: mock, layout: off, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { vm.loadedAt != nil }
        let feedRequests = mock.calls.filter { $0.method == "fetchShorts" }.count

        vm.layout.add(channel)
        await waitForTasks { ids(of: channel, in: vm) != nil }
        #expect(ids(of: channel, in: vm) == ["c1", "c2"])
        #expect(!mock.calls.contains { $0.method == "fetchPlaylistVideos" })
        #expect(mock.calls.filter { $0.method == "fetchShorts" }.count == feedRequests)
    }

    @Test("A failed refresh keeps the row's videos")
    func failedRefreshKeepsRow() async {
        let mock = mock()
        let vm = TVHomeFeedViewModel(api: mock, layout: layout(channel), localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { ids(of: channel, in: vm) != nil }

        mock.channelVideosError = APIError.httpError(500)
        let before = vm.loadedAt
        vm.load()
        await waitForTasks { vm.loadedAt != before && vm.loadingOwnRows.isEmpty }
        #expect(ids(of: channel, in: vm) == ["c1", "c2"])
    }

    @Test("A topic's See All page goes on with the next search page")
    func topicPages() async {
        let vm = TVHomeFeedViewModel(api: mock(), layout: layout(topic), localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { ids(of: topic, in: vm) != nil }

        vm.loadMoreOwnRow(topic)
        await waitForTasks { ids(of: topic, in: vm)?.count == 3 }
        #expect(ids(of: topic, in: vm) == ["new", "old", "t3"])
    }

    @Test("Watch Later as a row shows the videos added last first, like its page")
    func watchLaterNewestFirst() async {
        let mock = mock()
        mock.playlistVideosResult = VideoGroup(videos: [video("w1"), video("w2")], nextPageToken: "page2")
        mock.playlistPagesByToken = ["page2": VideoGroup(videos: [video("w3")])]
        let watchLater = HomeRowSource.playlist(id: "WL", title: "Watch Later")
        let vm = TVHomeFeedViewModel(api: mock, layout: layout(watchLater), localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await waitForTasks { ids(of: watchLater, in: vm) != nil }
        #expect(ids(of: watchLater, in: vm) == ["w3", "w2", "w1"])
    }

    @Test("Another account doesn't see the previous one's playlist")
    func accountChangeDropsRow() async {
        let mock = mock()
        let vm = TVHomeFeedViewModel(api: mock, layout: layout(playlist), localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await waitForTasks { ids(of: playlist, in: vm) != nil }

        mock.playlistVideosResult = VideoGroup(videos: [])
        vm.reloadForAccountChange(signedIn: true)
        await waitForTasks { !vm.isLoading && vm.loadingOwnRows.isEmpty }
        #expect(ids(of: playlist, in: vm) == nil)
    }

    @Test("Hide Shorts takes the Shorts out of own rows too")
    func hideShorts() async {
        let mock = mock()
        mock.playlistVideosResult = VideoGroup(videos: [video("p1"), video("short", short: true)])
        let vm = TVHomeFeedViewModel(
            api: mock, layout: layout(playlist), filter: FeedFilter(hidesShorts: true), localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { ids(of: playlist, in: vm) != nil }
        #expect(ids(of: playlist, in: vm) == ["p1"])
    }

    @Test("A refresh keeps the Shorts and Playlists rows until the new ones are there")
    func refreshKeepsLaterRows() async {
        let mock = mock()
        mock.shortsResult = VideoGroup(videos: [video("x1", short: true)])
        mock.playlistsResult = [PlaylistInfo(id: "PL1", title: "Mix")]
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await waitForTasks { vm.feed.rows.contains { $0.kind == .playlists } }

        var releaseShorts = false
        mock.feedGate = { method, _ in
            while method == "fetchShorts", !releaseShorts { await Task.yield() }
        }
        let before = vm.loadedAt
        vm.load()
        await waitForTasks { vm.loadedAt != before }
        #expect(vm.feed.rows.map(\.kind) == [.shorts, .playlists, .recommended])
        releaseShorts = true
    }
}
