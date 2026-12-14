import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - SearchGenerationTests
//
// A search replaced by a newer one may still answer. Its answer and its end must not touch
// the newer search's results, page token or spinner.

@MainActor
private final class SearchGates {
    var waiting: [String: CheckedContinuation<VideoGroup, Never>] = [:]

    func answer(_ query: String) async -> VideoGroup {
        await withCheckedContinuation { waiting[query] = $0 }
    }

    func release(_ query: String, videoId: String, nextPageToken: String? = nil) {
        waiting.removeValue(forKey: query)?.resume(
            returning: VideoGroup(
                title: query, videos: [Video(id: videoId, title: videoId, channelTitle: "C")],
                nextPageToken: nextPageToken))
    }
}

@Suite("SearchViewModel — replaced searches")
@MainActor
struct SearchGenerationTests {

    @Test("a replaced search's late answer leaves the newer search alone")
    func replacedSearchIsIgnored() async {
        let gates = SearchGates()
        let mock = MockInnerTubeAPI()
        mock.searchHandler = { await gates.answer($0) }
        let vm = SearchViewModel(api: mock, historyStore: SearchHistoryStore(suiteName: "test-\(UUID().uuidString)"))

        vm.query = "old"
        vm.search(recordHistory: false)
        await waitForTasks(until: { gates.waiting["old"] != nil })
        let oldSearch = vm.searchTask
        vm.query = "new"
        vm.search(recordHistory: false)
        await waitForTasks(until: { gates.waiting["new"] != nil })

        gates.release("old", videoId: "oldvid_AAAA", nextPageToken: "old-page")
        await oldSearch?.value
        #expect(vm.results.isEmpty)
        #expect(vm.isLoading)

        gates.release("new", videoId: "newvid_BBBB")
        await waitForTasks(until: { !vm.isLoading })
        #expect(vm.results.map(\.id) == ["newvid_BBBB"])
        vm.loadMore()
        await vm.searchTask?.value
        #expect(!mock.calls.contains { $0.args.last == "old-page" })
    }
}
