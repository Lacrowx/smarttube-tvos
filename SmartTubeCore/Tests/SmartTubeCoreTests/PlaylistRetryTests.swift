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

    @Test("Retry after a failed next page clears the error and loads that page")
    func retryNextPage() async {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = group(["a1", "a2"], next: "page2")
        mock.playlistPagesByToken = ["page2": group(["b1"])]
        let vm = PlaylistViewModel(api: mock)
        vm.load(playlistId: "PL1")
        await waitForTasks { !vm.videos.isEmpty }

        mock.errorToThrow = APIError.httpError(500)
        vm.loadMoreIfNeeded(lastVideo: vm.videos[1])
        await waitForTasks { vm.error != nil }
        #expect(vm.error != nil)

        mock.errorToThrow = nil
        vm.retry(playlistId: "PL1")
        #expect(vm.error == nil)
        await waitForTasks { vm.videos.count == 3 }
        #expect(vm.videos.map(\.id) == ["a1", "a2", "b1"])
    }

    @Test("Two near-end calls in one turn fetch the next page once")
    func nearEndTwiceInOneTurn() async {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = group(["a1", "a2"], next: "page2")
        mock.playlistPagesByToken = ["page2": group(["b1"])]
        let vm = PlaylistViewModel(api: mock)
        vm.load(playlistId: "PL1")
        await waitForTasks { !vm.videos.isEmpty && !vm.isLoading }

        vm.loadMoreIfNeeded(lastVideo: vm.videos[1])
        vm.loadMoreIfNeeded(lastVideo: vm.videos[1])
        await waitForTasks { !vm.isLoading }

        #expect(mock.calls.filter { $0.args == ["PL1", "page2"] }.count == 1)
        #expect(vm.videos.map(\.id) == ["a1", "a2", "b1"])
    }

    @Test("Coming back to the page keeps the next page that is still loading")
    func reappearKeepsNextPage() async {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = group(["a1", "a2"], next: "page2")
        mock.playlistPagesByToken = ["page2": group(["b1"])]
        let vm = PlaylistViewModel(api: mock)
        #expect(vm.isAwaitingContent, "a spinner, not the empty page, before the first load")
        vm.load(playlistId: "PL1")
        await waitForTasks { !vm.videos.isEmpty && !vm.isLoading }
        #expect(!vm.isAwaitingContent)

        vm.loadMoreIfNeeded(lastVideo: vm.videos[1])
        vm.load(playlistId: "PL1")
        await vm.fetchTask?.value

        #expect(vm.videos.map(\.id) == ["a1", "a2", "b1"])
        #expect(!vm.isLoading)
    }

    @Test("A replaced load that finishes late leaves the newer load's spinner on")
    func replacedLoadKeepsSpinner() async {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = group(["a1"])
        let gate = Gate()
        mock.feedGate = { _, _ in await gate.wait() }
        let vm = PlaylistViewModel(api: mock)
        vm.load(playlistId: "PL1")
        await waitForTasks { gate.waiting == 1 }
        let replaced = vm.fetchTask
        vm.load(playlistId: "PL1", refresh: true)
        await waitForTasks { gate.waiting == 2 }

        gate.release(0)
        await replaced?.value
        #expect(vm.isLoading)
        #expect(vm.videos.isEmpty)

        gate.release(1)
        await waitForTasks { !vm.isLoading }
        #expect(vm.videos.map(\.id) == ["a1"])
    }

    @Test("Retry after a failed first load loads the playlist")
    func retryFirstLoad() async {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = group(["a1"])
        mock.errorToThrow = APIError.httpError(500)
        let vm = PlaylistViewModel(api: mock)
        vm.load(playlistId: "PL1")
        await waitForTasks { vm.error != nil }

        mock.errorToThrow = nil
        vm.retry(playlistId: "PL1")
        await waitForTasks { !vm.videos.isEmpty }
        #expect(vm.error == nil)
        #expect(vm.videos.map(\.id) == ["a1"])
    }
}
