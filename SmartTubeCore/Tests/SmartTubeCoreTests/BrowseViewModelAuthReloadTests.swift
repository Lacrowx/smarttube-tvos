import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - BrowseViewModelAuthReloadTests
//
// The hourly token refresh must not wipe the open Library section, and a page fetch that
// finds nothing to fetch must not leave paging blocked.

@Suite("BrowseViewModel — token refresh and paging")
@MainActor
struct BrowseViewModelAuthReloadTests {

    private func subscriptionsVM(_ mock: MockInnerTubeAPI) -> BrowseViewModel {
        mock.subscriptionsResult = VideoGroup(
            title: "Subs", videos: [Video(id: "subvid_AAAA", title: "A", channelTitle: "C")], nextPageToken: "page2")
        let section = BrowseSection(id: "subscriptions", title: "Subscriptions", type: .subscriptions)
        return BrowseViewModel(api: mock, initialSection: section)
    }

    @Test("a refreshed token for the same sign-in does not reload the section")
    func tokenRefreshDoesNotReload() async {
        let mock = MockInnerTubeAPI()
        let vm = subscriptionsVM(mock)
        await vm.updateAuthToken("token-1")
        await waitForTasks(until: { !vm.videoGroups.isEmpty })
        let loads = mock.calls.filter { $0.method == "fetchSubscriptions" }.count

        await vm.updateAuthToken("token-2")
        await waitForTasks()

        #expect(mock.calls.filter { $0.method == "fetchSubscriptions" }.count == loads)
        #expect(!vm.videoGroups.isEmpty)
    }

    @Test("signing in still reloads the section")
    func signInReloads() async {
        let mock = MockInnerTubeAPI()
        let vm = subscriptionsVM(mock)
        await vm.updateAuthToken("token-1")
        await waitForTasks(until: { !vm.videoGroups.isEmpty })
        #expect(mock.calls.contains { $0.method == "fetchSubscriptions" && $0.args == ["nil"] })
    }

    @Test("a page fetch that finds no page token leaves paging usable")
    func emptyPageFetchResetsLoadingMore() async throws {
        let mock = MockInnerTubeAPI()
        let vm = subscriptionsVM(mock)
        await vm.updateAuthToken("token-1")
        await waitForTasks(until: { !vm.videoGroups.isEmpty })
        let last = try #require(vm.videoGroups.last?.videos.last)

        // The page request is queued, then a reload empties the list before it runs.
        vm.loadMoreIfNeeded(lastVideo: last)
        vm.loadContent(refresh: true, source: "test")
        await waitForTasks(until: { !vm.videoGroups.isEmpty })
        await waitForTasks()

        vm.loadMoreIfNeeded(lastVideo: last)
        await waitForTasks(until: { mock.calls.contains { $0.method == "fetchSubscriptions" && $0.args == ["page2"] } })
        #expect(mock.calls.contains { $0.method == "fetchSubscriptions" && $0.args == ["page2"] })
    }
}
