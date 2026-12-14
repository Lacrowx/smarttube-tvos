import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - DuplicateVideosTests
//
// SwiftUI lists need unique IDs. Search and Channel pages can repeat a video already shown: the
// first one stays. A playlist can hold a video twice: each entry keeps a position of its own.

@Suite("Duplicate videos in paged lists")
@MainActor
struct DuplicateVideosTests {

    private func video(_ id: String) -> Video { Video(id: id, title: id, channelTitle: "c") }

    private func group(_ ids: [String], next: String? = nil) -> VideoGroup {
        VideoGroup(title: "Page", videos: ids.map(video), nextPageToken: next)
    }

    @Test("appendNew keeps the first of each video, within a page too")
    func appendNewKeepsFirst() {
        var list = [video("a"), video("b")]
        list.appendNew([video("b"), video("c"), video("c"), video("a"), video("d")])
        #expect(list.map(\.id) == ["a", "b", "c", "d"])
    }

    @Test("Search: a later page repeating a result adds only the new ones")
    func searchDeduplicatesPages() async {
        let mock = MockInnerTubeAPI()
        mock.searchResult = group(["a", "b", "a"], next: "p2")
        let vm = SearchViewModel(api: mock, historyStore: SearchHistoryStore(suiteName: "test-\(UUID().uuidString)"))
        vm.query = "q"
        vm.search(recordHistory: false)
        await waitForTasks { !vm.results.isEmpty && !vm.isLoading }
        #expect(vm.results.map(\.id) == ["a", "b"])

        mock.searchResult = group(["b", "c"])
        vm.loadMore()
        await waitForTasks { vm.results.count == 3 }

        #expect(vm.results.map(\.id) == ["a", "b", "c"])
    }

    @Test("Channel: a later page repeating a video adds only the new ones")
    func channelDeduplicatesPages() async {
        let mock = MockInnerTubeAPI()
        mock.channelResult = (Channel(id: "UCc", title: "C"), VideoGroup(title: "Home", videos: []))
        mock.channelVideosResult = group(["a", "b"], next: "p2")
        mock.channelVideosPagesByToken = ["p2": group(["b", "c"])]
        let vm = ChannelViewModel(api: mock)
        await vm.loadAsync(channelId: "UCc")

        await vm.loadMoreAsync()

        #expect(vm.videos.map(\.id) == ["a", "b", "c"])
    }

    @Test("Playlist: a video in it twice keeps both entries, each with its own position")
    func playlistKeepsRepeatedEntries() async {
        let mock = MockInnerTubeAPI()
        // Unique: the hide notification reaches every view model alive in the test run.
        let hidden = "duplicate-videos-hidden"
        mock.playlistVideosResult = group(["a", hidden, "a"], next: "p2")
        mock.playlistPagesByToken = ["p2": group(["c"])]
        let vm = PlaylistViewModel(api: mock)
        vm.load(playlistId: "PL1")
        await waitForTasks { !vm.videos.isEmpty && !vm.isLoading }
        #expect(vm.videos.map(\.id) == ["a", hidden, "a"])
        #expect(vm.videos.map(\.playlistIndex) == [0, 1, 2])

        // A hidden video leaves the list; the next page still gets positions of its own.
        // The observer subscribes when its task starts, so post until it has handled one.
        await waitForTasks {
            if vm.videos.count == 2 { return true }
            NotificationCenter.default.post(name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": hidden])
            return false
        }
        vm.loadMoreIfNeeded(lastVideo: vm.videos[1])
        await waitForTasks { vm.videos.count == 3 }

        #expect(vm.videos.map(\.id) == ["a", "a", "c"])
        #expect(vm.videos.map(\.playlistIndex) == [0, 2, 3])
    }
}
