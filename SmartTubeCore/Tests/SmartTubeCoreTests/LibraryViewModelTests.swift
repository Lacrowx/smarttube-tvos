import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - LibraryViewModelTests
//
// The Library tab's sections, sign-in reloads, paging, and that a replaced load can neither
// show its answer nor end the newer load's spinner.

@Suite("LibraryViewModel")
@MainActor
struct LibraryViewModelTests {

    private func video(_ id: String, short: Bool = false) -> Video {
        Video(id: id, title: id, channelTitle: "C", isShort: short)
    }

    private func emptyLocalHistory() -> LocalWatchHistoryStore {
        LocalWatchHistoryStore(defaults: scratchDefaults("hist"))
    }

    private func subscriptionsVM(_ mock: MockInnerTubeAPI) -> LibraryViewModel {
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("subvid_AAAA")], nextPageToken: "page2")
        return LibraryViewModel(api: mock)
    }

    // MARK: Sections

    @Test("signed in, Subscriptions shows the account's feed")
    func subscriptions() async {
        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("subvid_AAAA")])
        let vm = LibraryViewModel(api: mock)
        await vm.updateAuthToken("fake-token")
        await waitForTasks(until: { !vm.videos.isEmpty })

        #expect(mock.calls.contains { $0.method == "fetchSubscriptions" })
        #expect(vm.videos.map(\.id) == ["subvid_AAAA"])
        #expect(!vm.isLoading)
        #expect(vm.loadedAt != nil)
    }

    @Test("Subscriptions is sorted by date, so Shorts without one stay out")
    func subscriptionsWithoutUndatedShorts() async {
        var dated = video("dated_short", short: true)
        dated.publishedAt = Date(timeIntervalSince1970: 1_000)
        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(
            title: "Subs", videos: [video("undated_short", short: true), video("subvid_AAAA"), dated])
        let vm = LibraryViewModel(api: mock)
        await vm.updateAuthToken("fake-token")
        await waitForTasks(until: { !vm.videos.isEmpty })

        #expect(vm.videos.map(\.id) == ["dated_short", "subvid_AAAA"])
    }

    @Test("History shows the account's history")
    func history() async {
        let mock = MockInnerTubeAPI()
        mock.historyResult = VideoGroup(title: "History", videos: [video("histvid_AAAA")])
        let vm = LibraryViewModel(api: mock, section: .history, localHistory: emptyLocalHistory())
        vm.loadIfNeeded()
        await waitForTasks(until: { !vm.videos.isEmpty })

        #expect(vm.videos.map(\.id) == ["histvid_AAAA"])
    }

    @Test("History: this device's history first, then the account's without repeats (#150)")
    func historyMergesLocalFirst() async {
        let mock = MockInnerTubeAPI()
        mock.historyResult = VideoGroup(title: "History", videos: [video("histvid_AAAA"), video("histvid_BBBB")])
        let local = emptyLocalHistory()
        local.record(video("histvid_BBBB"))
        local.record(video("localonly_CCCC"))
        let vm = LibraryViewModel(api: mock, section: .history, localHistory: local)
        vm.loadIfNeeded()
        await waitForTasks(until: { vm.videos.count == 3 })

        #expect(vm.videos.map(\.id) == ["localonly_CCCC", "histvid_BBBB", "histvid_AAAA"])
    }

    @Test("History: this device's history shows when the account's fails (#150)")
    func historyLocalOnly() async {
        struct Failure: Error {}
        let mock = MockInnerTubeAPI()
        mock.errorToThrow = Failure()
        let local = emptyLocalHistory()
        local.record(video("localonly_CCCC"))
        let vm = LibraryViewModel(api: mock, section: .history, localHistory: local)
        vm.loadIfNeeded()
        await waitForTasks(until: { !vm.videos.isEmpty })

        #expect(vm.videos.map(\.id) == ["localonly_CCCC"])
        #expect(vm.error == nil)
    }

    @Test("History: the failure shows when the account's fails and this device has none")
    func historyFailure() async {
        struct Failure: Error {}
        let mock = MockInnerTubeAPI()
        mock.errorToThrow = Failure()
        let vm = LibraryViewModel(api: mock, section: .history, localHistory: emptyLocalHistory())
        vm.loadIfNeeded()
        await waitForTasks(until: { !vm.isLoading })

        #expect(vm.error is Failure)
    }

    @Test("History off in Settings: History shows nothing and fetches nothing")
    func historyOff() async {
        let mock = MockInnerTubeAPI()
        mock.historyResult = VideoGroup(title: "History", videos: [video("histvid_AAAA")])
        let vm = LibraryViewModel(api: mock, section: .history, localHistory: emptyLocalHistory())
        vm.updateHistoryEnabled(false)
        vm.loadIfNeeded()
        await waitForTasks(until: { vm.loadedAt != nil })

        #expect(vm.videos.isEmpty)
        #expect(!mock.calls.contains { $0.method == "fetchHistory" })
    }

    @Test("Playlists show as cards whose ID is the playlist's")
    func playlists() async {
        let mock = MockInnerTubeAPI()
        mock.playlistsResult = [PlaylistInfo(id: "PL1", title: "Mix", videoCount: 3)]
        let vm = LibraryViewModel(api: mock, section: .playlists)
        vm.loadIfNeeded()
        await waitForTasks(until: { !vm.videos.isEmpty })

        #expect(vm.videos.map(\.id) == ["PL1"])
        #expect(vm.videos.first?.playlistId == "PL1")
        #expect(vm.videos.first?.channelTitle == "3 videos")
    }

    @Test("selecting a section loads it; selecting the one shown does nothing")
    func selectSection() async {
        let mock = MockInnerTubeAPI()
        mock.playlistsResult = [PlaylistInfo(id: "PL1", title: "Mix")]
        let vm = subscriptionsVM(mock)
        await vm.updateAuthToken("token")
        await waitForTasks(until: { !vm.videos.isEmpty })

        vm.select(.playlists)
        await waitForTasks(until: { vm.videos.first?.id == "PL1" })
        let shownLoad = vm.loadTask
        vm.select(.playlists)

        #expect(vm.loadTask == shownLoad)
        #expect(vm.section == .playlists)
        #expect(mock.calls.filter { $0.method == "fetchUserPlaylists" }.count == 1)
    }

    // MARK: Sign-in

    @Test("a refreshed token for the same sign-in does not reload the section")
    func tokenRefreshDoesNotReload() async {
        let mock = MockInnerTubeAPI()
        let vm = subscriptionsVM(mock)
        await vm.updateAuthToken("token-1")
        await vm.loadTask?.value
        let firstLoad = vm.loadTask
        let loads = mock.calls.filter { $0.method == "fetchSubscriptions" }.count

        await vm.updateAuthToken("token-2")

        #expect(vm.loadTask == firstLoad)

        #expect(mock.calls.filter { $0.method == "fetchSubscriptions" }.count == loads)
        #expect(!vm.videos.isEmpty)
    }

    @Test("another account reloads the section, though its token looks like a refresh")
    func accountChangeReloads() async {
        let mock = MockInnerTubeAPI()
        let vm = subscriptionsVM(mock)
        await vm.updateAuthToken("token-a")
        await vm.loadTask?.value

        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("subvid_BBBB")])
        vm.reloadForAccountChange(signedIn: true)
        await vm.loadTask?.value
        await vm.updateAuthToken("token-b")

        #expect(vm.videos.map(\.id) == ["subvid_BBBB"])
    }

    @Test("Library isn't loaded before it is shown")
    func noLoadAtCreation() {
        let mock = MockInnerTubeAPI()
        let vm = LibraryViewModel(api: mock)
        #expect(vm.loadTask == nil)
        #expect(mock.calls.isEmpty)
    }

    @Test("before its first load and while loading the section awaits content; a failure ends it")
    func awaitingContent() async {
        struct Failure: Error {}
        let mock = MockInnerTubeAPI()
        mock.errorToThrow = Failure()
        let vm = LibraryViewModel(api: mock, section: .playlists)
        #expect(vm.isAwaitingContent)

        vm.loadIfNeeded()
        await waitForTasks(until: { vm.error != nil })
        #expect(!vm.isAwaitingContent)
    }

    // MARK: Paging

    @Test("a reload while a page is queued leaves paging usable")
    func pageAfterReload() async {
        let mock = MockInnerTubeAPI()
        let vm = subscriptionsVM(mock)
        await vm.updateAuthToken("token-1")
        await waitForTasks(until: { !vm.videos.isEmpty })

        vm.loadMore()
        vm.reload()
        await waitForTasks(until: { !vm.videos.isEmpty && !vm.isLoading })

        vm.loadMore()
        await waitForTasks(until: { mock.calls.contains { $0.method == "fetchSubscriptions" && $0.args == ["page2"] } })
        #expect(mock.calls.contains { $0.method == "fetchSubscriptions" && $0.args == ["page2"] })
    }

    @Test("the next page counts as loading until it is there")
    func nextPageIsLoading() async {
        let mock = MockInnerTubeAPI()
        let vm = subscriptionsVM(mock)
        await vm.updateAuthToken("token")
        await waitForTasks(until: { !vm.isLoading })
        let gate = Gate()
        mock.feedGate = { _, _ in await gate.wait() }

        vm.loadMore()
        await waitForTasks(until: { gate.waiting == 1 })
        #expect(vm.isLoading)

        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("subvid_BBBB")])
        gate.release(0)
        await waitForTasks(until: { !vm.isLoading })
        #expect(vm.videos.map(\.id) == ["subvid_AAAA", "subvid_BBBB"])
    }

    @Test("a first page the filter hides entirely fetches on to the next")
    func hiddenFirstPage() async {
        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(
            title: "Subs", videos: [video("s1", short: true)], nextPageToken: "p2")
        mock.feedGate = { _, token in
            if token == "p2" { mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [self.video("v2")]) }
        }
        let vm = LibraryViewModel(api: mock)
        vm.filter = FeedFilter(hidesShorts: true)
        await vm.updateAuthToken("token")
        await waitForTasks(until: { !vm.displayedVideos.isEmpty })

        #expect(vm.displayedVideos.map(\.id) == ["v2"])
    }

    // MARK: Changes on this device

    @Test("signed out, the open Channels section follows a follow and an unfollow")
    func localFollows() async {
        let store = LocalSubscriptionStore(suiteName: scratchSuiteName("library-follows"))
        await store.follow(LocalChannel(id: "UCa", title: "A", thumbnailURL: nil))
        let vm = LibraryViewModel(api: MockInnerTubeAPI(), section: .channels, localSubscriptions: store)
        vm.loadIfNeeded()
        await waitForTasks(until: { vm.channels.map(\.id) == ["UCa"] && !vm.isLoading })

        await store.follow(LocalChannel(id: "UCb", title: "B", thumbnailURL: nil))
        await waitForTasks(until: { vm.channels.count == 2 && !vm.isLoading })
        #expect(Set(vm.channels.map(\.id)) == ["UCa", "UCb"])

        let load = vm.loadTask
        await store.unfollow(channelId: "UCa")
        await waitForTasks(until: { vm.channels.count == 1 })
        #expect(vm.channels.map(\.id) == ["UCb"])
        #expect(vm.loadTask == load, "an unfollowed channel leaves in place, without a reload")
    }

    @Test("signed in, subscribing while Subscriptions is open fetches the channel's videos")
    func subscribingReloadsSubscriptions() async {
        let mock = MockInnerTubeAPI()
        let vm = subscriptionsVM(mock)
        await vm.updateAuthToken("token")
        await vm.loadTask?.value
        mock.calls = []

        vm.applySubscriptionChange(channelId: "UCnew", subscribed: true, channel: nil)
        await vm.loadTask?.value

        #expect(mock.calls.map(\.method) == ["fetchSubscriptions"])
    }

    @Test("clearing this device's history empties the open History section")
    func clearedHistory() async {
        let history = emptyLocalHistory()
        history.record(video("local_AAAAA"))
        let vm = LibraryViewModel(api: MockInnerTubeAPI(), section: .history, localHistory: history)
        vm.loadIfNeeded()
        await waitForTasks(until: { !vm.videos.isEmpty && !vm.isLoading })

        history.clear()
        await waitForTasks(until: { vm.videos.isEmpty && !vm.isLoading })

        #expect(vm.videos.isEmpty)
    }

    // MARK: Replaced loads

    @Test("a replaced load neither shows its answer nor ends the newer load's spinner")
    func replacedLoad() async {
        let mock = MockInnerTubeAPI()
        let gate = Gate()
        mock.feedGate = { _, _ in await gate.wait() }
        let vm = LibraryViewModel(api: mock)
        await vm.updateAuthToken("token")  // first load, held
        await waitForTasks(until: { gate.waiting == 1 })
        let firstLoad = vm.loadTask
        vm.reload()  // second load, held
        await waitForTasks(until: { gate.waiting == 2 })

        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("old")])
        gate.release(0)
        await firstLoad?.value
        #expect(vm.isLoading)
        #expect(vm.videos.isEmpty)

        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("new")])
        gate.release(1)
        await waitForTasks(until: { !vm.isLoading })
        #expect(vm.videos.map(\.id) == ["new"])
    }
}
