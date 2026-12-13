import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - PlaylistRetryTests
//
// The playlist screen's error alert offers Retry. It clears the error and fetches again, also
// when the failure was a later page and the first page's videos are already shown.

@Suite("Playlist retry")
@MainActor
struct PlaylistRetryTests {
    private func group(_ ids: [String], next: String? = nil) -> VideoGroup {
        var group = VideoGroup(title: "Playlist", videos: ids.map { Video(id: $0, title: $0, channelTitle: "c") })
        group.nextPageToken = next
        return group
    }

    private func settle(until condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { await Task.yield() }
    }

    @Test("Retry after a failed next page clears the error and loads that page")
    func retryNextPage() async {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = group(["a1", "a2"], next: "page2")
        mock.playlistPagesByToken = ["page2": group(["b1"])]
        let vm = PlaylistViewModel(api: mock)
        vm.load(playlistId: "PL1")
        await settle { !vm.videos.isEmpty }

        mock.errorToThrow = APIError.httpError(500)
        vm.loadMoreIfNeeded(lastVideo: vm.videos[1])
        await settle { vm.error != nil }
        #expect(vm.error != nil)

        mock.errorToThrow = nil
        vm.retry(playlistId: "PL1")
        #expect(vm.error == nil)
        await settle { vm.videos.count == 3 }
        #expect(vm.videos.map(\.id) == ["a1", "a2", "b1"])
    }

    @Test("Retry after a failed first load loads the playlist")
    func retryFirstLoad() async {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = group(["a1"])
        mock.errorToThrow = APIError.httpError(500)
        let vm = PlaylistViewModel(api: mock)
        vm.load(playlistId: "PL1")
        await settle { vm.error != nil }

        mock.errorToThrow = nil
        vm.retry(playlistId: "PL1")
        await settle { !vm.videos.isEmpty }
        #expect(vm.error == nil)
        #expect(vm.videos.map(\.id) == ["a1"])
    }
}
