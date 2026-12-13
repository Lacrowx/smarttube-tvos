import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - PlaylistOrderTests

@Suite("Playlist order")
@MainActor
struct PlaylistOrderTests {
    private func video(_ id: String) -> Video { Video(id: id, title: id, channelTitle: "c") }

    private func group(_ ids: [String], next: String? = nil) -> VideoGroup {
        var group = VideoGroup(title: "Playlist", videos: ids.map(video))
        group.nextPageToken = next
        return group
    }

    private func settle(until condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { await Task.yield() }
    }

    /// A playlist of three pages: a1 a2 · b1 b2 · c1.
    private func pagedMock() -> MockInnerTubeAPI {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = group(["a1", "a2"], next: "page2")
        mock.playlistPagesByToken = ["page2": group(["b1", "b2"], next: "page3"), "page3": group(["c1"])]
        return mock
    }

    @Test("Watch Later loads every page and shows the videos added last first")
    func watchLaterNewestFirst() async {
        let mock = pagedMock()
        let vm = PlaylistViewModel(api: mock)
        vm.load(playlistId: "WL")
        await settle { !vm.videos.isEmpty }

        #expect(vm.videos.map(\.id) == ["c1", "b2", "b1", "a2", "a1"])
        // Positions follow the order shown: the queue plays from the card that was picked.
        #expect(vm.videos.map(\.playlistIndex) == [0, 1, 2, 3, 4])
        let pageRequests = mock.calls.filter { $0.method == "fetchPlaylistVideos" }.map { $0.args[1] }
        #expect(pageRequests == ["nil", "page2", "page3"])

        // Nothing is left to page in.
        vm.loadMoreIfNeeded(lastVideo: vm.videos[4])
        await settle { false }
        #expect(mock.calls.filter { $0.method == "fetchPlaylistVideos" }.count == 3)
    }

    @Test("Other playlists keep their order and load a page at a time")
    func otherPlaylistsUnchanged() async {
        let mock = pagedMock()
        let vm = PlaylistViewModel(api: mock)
        vm.load(playlistId: "PL123")
        await settle { !vm.videos.isEmpty }
        #expect(vm.videos.map(\.id) == ["a1", "a2"])

        vm.loadMoreIfNeeded(lastVideo: vm.videos[1])
        await settle { vm.videos.count == 4 }
        #expect(vm.videos.map(\.id) == ["a1", "a2", "b1", "b2"])
    }
}
