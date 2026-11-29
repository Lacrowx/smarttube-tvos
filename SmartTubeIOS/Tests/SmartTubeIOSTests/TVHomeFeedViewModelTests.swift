import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - TVHomeFeedViewModelTests

@Suite("tvOS Home feed view model")
@MainActor
struct TVHomeFeedViewModelTests {

    private func video(
        _ id: String, channel: String = "other", short: Bool = false, progress: Double? = nil
    )
        -> Video
    {
        Video(
            id: id, title: id, channelTitle: channel, channelId: channel, isShort: short, watchProgress: progress)
    }

    /// The mock answers synchronously, so yielding lets every queued task finish.
    private func settle(until condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { await Task.yield() }
    }

    private func signedInMock() -> MockInnerTubeAPI {
        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: (1...6).map { video("s\($0)", channel: "sub") })
        mock.homeRowsResult = [
            VideoGroup(title: "Home", videos: [video("r-sub", channel: "sub")] + (1...6).map { video("r\($0)") })
        ]
        mock.channelsResult = [Channel(id: "sub", title: "Sub")]
        mock.shortsResult = VideoGroup(title: "Shorts", videos: [video("x1", short: true)])
        mock.historyResult = VideoGroup(title: "History", videos: [video("h1", progress: 0.5)])
        mock.relatedResults = ["h1": [video("rel1"), video("rel-sub", channel: "sub")]]
        mock.playlistsResult = [PlaylistInfo(id: "WL", title: "Watch Later")]
        return mock
    }

    @Test("Signed in: every row appears and subscribed channels stay out of discovery")
    func signedInRows() async {
        let mock = signedInMock()
        let vm = TVHomeFeedViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        #expect(
            vm.feed.rows.map(\.kind) == [
                .continueWatching, .subscriptions, .becauseYouWatched, .shorts, .playlists, .recommended,
            ])
        let discovery = vm.feed.rows.filter { $0.kind == .recommended || $0.kind == .becauseYouWatched }
            .flatMap(\.videos).map(\.id)
        #expect(!discovery.contains("r-sub"))
        #expect(!discovery.contains("rel-sub"))
        #expect(vm.feed.featured.count == 5)
        #expect(vm.loadedAt != nil)
    }

    @Test("Signed out: no personal requests, only recommendations and Shorts")
    func signedOut() async {
        let mock = signedInMock()
        let vm = TVHomeFeedViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await settle { vm.feed.rows.contains { $0.kind == .shorts } }

        let methods = Set(mock.calls.map(\.method))
        #expect(!methods.contains("fetchSubscriptions"))
        #expect(!methods.contains("fetchHistory"))
        #expect(vm.feed.rows.map(\.kind) == [.shorts, .recommended])
    }

    @Test("Hide Shorts removes the Shorts row")
    func hideShorts() async {
        let vm = TVHomeFeedViewModel(api: signedInMock(), hideShorts: true)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        #expect(!vm.feed.rows.contains { $0.kind == .shorts })
    }

    @Test("Not interested removes the video from the page")
    func hideVideo() async {
        let vm = TVHomeFeedViewModel(api: signedInMock())
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        NotificationCenter.default.post(name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": "s6"])
        await settle { !vm.feed.rows.flatMap(\.videos).contains { $0.id == "s6" } }

        let ids = vm.feed.featured.map(\.video.id) + vm.feed.rows.flatMap(\.videos).map(\.id)
        #expect(!ids.contains("s6"))
    }

    @Test("A refreshed token reloads Home after a load that failed with the expired one")
    func reloadAfterFailedLoad() async {
        let mock = signedInMock()
        mock.errorToThrow = APIError.httpError(401)
        let vm = TVHomeFeedViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken("expired")
        await settle { vm.loadedAt != nil }
        #expect(!vm.feed.rows.contains { $0.kind == .subscriptions })

        mock.errorToThrow = nil
        await vm.updateAuthToken("fresh")
        await settle { vm.feed.rows.contains { $0.kind == .subscriptions } }
        #expect(vm.feed.rows.contains { $0.kind == .subscriptions })
    }

    @Test("A routine token refresh after a good load doesn't reload Home")
    func noReloadOnRoutineRefresh() async {
        let mock = signedInMock()
        let vm = TVHomeFeedViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        await vm.updateAuthToken("token2")
        await settle { false }
        #expect(mock.calls.filter { $0.method == "fetchSubscriptions" }.count == 1)
    }

    @Test("Hiding a because-you-watched row brings in the next watched video")
    func hideRelatedRow() async {
        let mock = signedInMock()
        mock.historyResult = VideoGroup(
            title: "History", videos: [video("h1", progress: 0.5), video("h2"), video("h3")])
        mock.relatedResults = ["h1": [video("a")], "h2": [video("b")], "h3": [video("c")]]
        let vm = TVHomeFeedViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        let sources = { vm.feed.rows.compactMap(\.relatedSourceID) }
        await settle { sources() == ["h1", "h2"] }
        #expect(sources() == ["h1", "h2"])

        vm.hiddenRelatedSources = ["h1"]
        await settle { sources() == ["h2", "h3"] }
        #expect(sources() == ["h2", "h3"])
    }

    @Test("When YouTube's feed ends, Recommended continues with related videos")
    func recommendedContinuesWithRelated() async {
        let mock = signedInMock()
        mock.historyResult = VideoGroup(
            title: "History", videos: [video("h1", progress: 0.5), video("h2"), video("h3")])
        mock.relatedResults = [
            "h1": [video("byw1")], "h2": [video("byw2")],
            "h3": (1...10).map { video("more\($0)") },
        ]
        let vm = TVHomeFeedViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }
        let recommended = { vm.feed.rows.first { $0.kind == .recommended }?.videos.map(\.id) ?? [] }
        let before = recommended()

        vm.loadMoreRecommended()
        await settle { recommended().count > before.count }

        // h1 and h2 already feed the Because You Watched rows, so h3 is next.
        #expect(Array(recommended().dropFirst(before.count)) == (1...10).map { "more\($0)" })
    }

    @Test("A related fetch that adds nothing visible doesn't stop paging")
    func emptyFetchKeepsPaging() async {
        let mock = signedInMock()
        mock.historyResult = VideoGroup(
            title: "History", videos: [video("h1", progress: 0.5), video("h2"), video("h3"), video("h4")])
        mock.relatedResults = [
            "h3": [video("sub-only", channel: "sub")],  // filtered: subscribed channel
            "h4": (1...8).map { video("next\($0)") },
        ]
        let vm = TVHomeFeedViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }
        let recommended = { vm.feed.rows.first { $0.kind == .recommended }?.videos.map(\.id) ?? [] }

        vm.loadMoreRecommended()
        await settle { recommended().contains("next8") }

        #expect(recommended().contains("next8"))
        #expect(!recommended().contains("sub-only"))
    }
}
