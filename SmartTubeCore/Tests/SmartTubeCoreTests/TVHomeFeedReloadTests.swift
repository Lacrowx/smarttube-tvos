import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - TVHomeFeedReloadTests
//
// Work started for one Home load (a Recommended page, a subscriptions refetch, Continue
// Watching) can answer after a reload or an account switch. Its answer must not land in the new
// feed, and a page still in flight must not hold up the new feed's paging.

/// Holds chosen feed requests until released, and answers Home pages by continuation token.
@MainActor
private final class FeedRouter {
    /// Home pages by continuation token ("first" for the first page).
    var homePages: [String: [VideoGroup]] = [:]
    /// Requests to hold, as "method token" (token "nil" for none).
    var holding: Set<String> = []
    private(set) var held: [String: CheckedContinuation<Void, Never>] = [:]

    func install(on mock: MockInnerTubeAPI) {
        mock.feedGate = { [unowned self, unowned mock] method, token in
            let key = "\(method) \(token ?? "nil")"
            if holding.contains(key) {
                holding.remove(key)
                await withCheckedContinuation { held[key] = $0 }
            }
            if method == "fetchHomeRows" { mock.homeRowsResult = homePages[token ?? "first"] ?? [] }
        }
    }

    func release(_ key: String) { held.removeValue(forKey: key)?.resume() }
}

@Suite("tvOS Home feed: reloads drop older work")
@MainActor
struct TVHomeFeedReloadTests {

    private func video(_ id: String, channel: String = "other", progress: Double? = nil) -> Video {
        Video(id: id, title: id, channelTitle: channel, channelId: channel, watchProgress: progress)
    }

    private func page(_ ids: [String], next: String? = nil) -> [VideoGroup] {
        [VideoGroup(title: "Home", videos: ids.map { video($0) }, nextPageToken: next)]
    }

    private func settle(until condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { await Task.yield() }
    }

    private func shown(_ vm: TVHomeFeedViewModel) -> [String] {
        vm.feed.featured.map(\.video.id) + vm.feed.rows.flatMap(\.videos).map(\.id)
    }

    private func requested(_ mock: MockInnerTubeAPI, _ method: String, _ token: String) -> Bool {
        mock.calls.contains { $0.method == method && $0.args == [token] }
    }

    @Test("A Recommended page of the previous load neither lands nor holds up the new feed's paging")
    func stalePageAfterReload() async {
        let mock = MockInnerTubeAPI()
        let router = FeedRouter()
        router.install(on: mock)
        router.homePages = [
            "first": page((1...6).map { "a\($0)" }, next: "a-p2"),
            "a-p2": page(["stale1", "stale2"], next: "stale-p3"),
        ]
        router.holding = ["fetchHomeRows a-p2"]
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { router.held["fetchHomeRows a-p2"] != nil }

        // Another account's feed.
        router.homePages["first"] = page((1...6).map { "b\($0)" }, next: "b-p2")
        router.homePages["b-p2"] = page(["b7", "b8"])
        vm.reloadForAccountChange(signedIn: true)
        await settle { requested(mock, "fetchHomeRows", "b-p2") }
        #expect(requested(mock, "fetchHomeRows", "b-p2"), "the old page in flight held up the new feed's paging")
        await settle { false }

        router.release("fetchHomeRows a-p2")
        await settle { false }
        #expect(!shown(vm).contains { $0.hasPrefix("stale") })
        #expect(shown(vm).contains("b7"))

        vm.loadMoreRecommended()
        await settle { false }
        #expect(!requested(mock, "fetchHomeRows", "stale-p3"))
    }

    @Test("The token arriving again during the first load doesn't start it over")
    func firstLoadRunsOnce() async {
        let mock = MockInnerTubeAPI()
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await vm.updateAuthToken("token")
        await settle { vm.loadedAt != nil && !vm.isLoading }
        await settle { false }

        #expect(mock.calls.filter { $0.method == "fetchSubscriptions" }.count == 1)
    }

    @Test("A cleared watch history leaves Continue Watching at once; the account's stays")
    func clearedHistory() async {
        let mock = MockInnerTubeAPI()
        mock.historyResult = VideoGroup(title: "History", videos: [video("account", progress: 0.5)])
        var local = [video("local", progress: 0.5)]
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { local })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { shown(vm).contains("local") && !vm.isLoading }
        #expect(shown(vm).contains("local"))

        local = []
        NotificationCenter.default.post(name: .localWatchHistoryDidClear, object: LocalWatchHistoryStore.shared)
        await settle { !shown(vm).contains("local") }

        #expect(!shown(vm).contains("local"))
        #expect(shown(vm).contains("account"))
    }

    @Test("A watch history cleared while Home loads doesn't come back with the load")
    func historyClearedDuringLoad() async {
        let mock = MockInnerTubeAPI()
        let router = FeedRouter()
        router.install(on: mock)
        router.holding = ["fetchSubscriptions nil"]
        var local = [video("local", progress: 0.5)]
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { local })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { router.held["fetchSubscriptions nil"] != nil }

        local = []
        router.release("fetchSubscriptions nil")
        await settle { vm.loadedAt != nil && !vm.isLoading }

        #expect(vm.loadedAt != nil)
        #expect(!shown(vm).contains("local"))
    }

    @Test("A subscriptions refetch of the previous load doesn't replace the new account's")
    func staleSubscriptionsAfterReload() async {
        let mock = MockInnerTubeAPI()
        let router = FeedRouter()
        router.install(on: mock)
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("subA", channel: "A")])
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.loadedAt != nil && !vm.isLoading }

        router.holding = ["fetchSubscriptions nil"]
        vm.applySubscriptionChange(channelId: "A", subscribed: true)
        await settle { router.held["fetchSubscriptions nil"] != nil }

        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("subB", channel: "B")])
        vm.reloadForAccountChange(signedIn: true)
        await settle { shown(vm).contains("subB") }

        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("staleSub", channel: "A")])
        router.release("fetchSubscriptions nil")
        await settle { false }
        #expect(shown(vm).contains("subB"))
        #expect(!shown(vm).contains("staleSub"))
    }

    @Test("A Continue Watching refresh of the previous load doesn't replace the new account's history")
    func staleHistoryAfterReload() async {
        let mock = MockInnerTubeAPI()
        let router = FeedRouter()
        router.install(on: mock)
        mock.historyResult = VideoGroup(title: "History", videos: [video("histA", progress: 0.5)])
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.loadedAt != nil && !vm.isLoading }

        router.holding = ["fetchHistory nil"]
        vm.refreshContinueWatching()
        await settle { router.held["fetchHistory nil"] != nil }

        mock.historyResult = VideoGroup(title: "History", videos: [video("histB", progress: 0.5)])
        vm.reloadForAccountChange(signedIn: true)
        await settle { shown(vm).contains("histB") }

        mock.historyResult = VideoGroup(title: "History", videos: [video("staleHist", progress: 0.5)])
        router.release("fetchHistory nil")
        await settle { false }
        #expect(shown(vm).contains("histB"))
        #expect(!shown(vm).contains("staleHist"))
    }

    @Test("Shorts of the previous load don't come back after the new feed's")
    func staleShortsAfterReload() async {
        let mock = MockInnerTubeAPI()
        let router = FeedRouter()
        router.install(on: mock)
        router.homePages = ["first": page(["a1"])]
        mock.shortsResult = VideoGroup(title: "Shorts", videos: [video("staleShort")])
        router.holding = ["fetchShorts nil"]
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.loadedAt != nil && router.held["fetchShorts nil"] != nil }

        mock.shortsResult = VideoGroup(title: "Shorts", videos: [video("newShort")])
        vm.reloadForAccountChange(signedIn: true)
        await settle { vm.sources.shorts.map(\.id) == ["newShort"] }
        router.release("fetchShorts nil")
        await settle { false }

        #expect(vm.sources.shorts.map(\.id) == ["newShort"])
    }

    @Test("A refresh that gets nothing keeps the feed, unless another account signed in", arguments: [false, true])
    func failedRefresh(ofAnotherAccount: Bool) async {
        let mock = MockInnerTubeAPI()
        let router = FeedRouter()
        router.install(on: mock)
        router.homePages = ["first": page(["a1"])]
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.loadedAt != nil && !vm.isLoading }
        let loadedAt = vm.loadedAt

        mock.errorToThrow = APIError.httpError(503)
        if ofAnotherAccount { vm.reloadForAccountChange(signedIn: true) } else { vm.load() }
        #expect(vm.isLoading)
        await settle { !vm.isLoading }

        #expect(!vm.isLoading)
        #expect(shown(vm) == (ofAnotherAccount ? [] : ["a1"]))
        #expect(vm.emptyReason == (ofAnotherAccount ? .failed : nil))
        #expect((vm.loadedAt == loadedAt) == !ofAnotherAccount, "a feed that was kept is as old as before")
    }
}
