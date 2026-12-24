import Foundation
import Testing

@testable import SmartTubeCore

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

    @Test("Signed in: every row appears, Recommended last and with subscribed channels too")
    func signedInRows() async {
        let mock = signedInMock()
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        #expect(
            vm.feed.rows.map(\.kind) == [
                .continueWatching, .subscriptions, .shorts, .playlists, .recommended,
            ])
        let shown = vm.feed.featured.map(\.video.id) + vm.feed.rows.flatMap(\.videos).map(\.id)
        #expect(shown.contains("r-sub"))
        #expect(shown.contains("rel-sub"))
        #expect(vm.feed.featured.count == 5)
        #expect(vm.loadedAt != nil)
    }

    @Test("Home with everything turned off says so, not that loading failed")
    func everythingOff() async {
        let vm = TVHomeFeedViewModel(
            api: signedInMock(), layout: HomeLayout(builtInRows: []), filter: FeedFilter(hidesShorts: true),
            localHistory: { [] })
        defer { vm.cancel() }
        vm.showFeatured = false
        #expect(vm.emptyReason == .loading)
        await vm.updateAuthToken("token")
        await settle { vm.emptyReason == .nothingToShow }
        #expect(vm.emptyReason == .nothingToShow)

        vm.showFeatured = true
        #expect(vm.emptyReason == nil)
        #expect(vm.feed.featured.count == 5)
    }

    @Test("Hide Shorts alone decides about the Shorts row, also when it was saved as turned off")
    func hideShortsDecidesShortsRow() async {
        let vm = TVHomeFeedViewModel(
            api: signedInMock(), layout: HomeLayout(builtInRows: [.subscriptions]), localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .shorts } }
        #expect(vm.feed.rows.map(\.kind) == [.subscriptions, .shorts])

        vm.filter = FeedFilter(hidesShorts: true)
        #expect(vm.feed.rows.map(\.kind) == [.subscriptions])
    }

    @Test("Home with nothing loaded says that loading failed")
    func nothingLoaded() async {
        let vm = TVHomeFeedViewModel(api: MockInnerTubeAPI(), localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.emptyReason == .failed }
        #expect(vm.emptyReason == .failed)
    }

    @Test("Signed out: no personal requests, only recommendations and Shorts")
    func signedOut() async {
        let mock = signedInMock()
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await settle { vm.feed.rows.contains { $0.kind == .shorts } }

        let methods = Set(mock.calls.map(\.method))
        #expect(!methods.contains("fetchSubscriptions"))
        #expect(!methods.contains("fetchHistory"))
        #expect(vm.feed.rows.map(\.kind) == [.shorts, .recommended])
    }

    @Test("Signed out: videos watched on this device aren't recommended")
    func signedOutLeavesOutWatched() async {
        let vm = TVHomeFeedViewModel(api: signedInMock(), localHistory: { [self.video("r2")] })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await settle { vm.feed.rows.contains { $0.kind == .shorts } }

        let ids = vm.feed.featured.map(\.video.id) + vm.feed.rows.flatMap(\.videos).map(\.id)
        #expect(ids.contains("r1"))
        #expect(!ids.contains("r2"))
        #expect(!vm.feed.rows.contains { $0.kind == .continueWatching })
    }

    @Test("Hide Shorts removes the Shorts row")
    func hideShorts() async {
        let vm = TVHomeFeedViewModel(api: signedInMock(), filter: FeedFilter(hidesShorts: true), localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        #expect(!vm.feed.rows.contains { $0.kind == .shorts })
    }

    @Test("Hide Video Premieres and Hide Live Shorts take effect at once, featured videos and own rows included")
    func hidePremieresAndLiveShorts() async {
        let mock = signedInMock()
        let premiere = Video(id: "premiere", title: "p", channelTitle: "sub", isUpcoming: true)
        let liveShort = Video(id: "live", title: "l", channelTitle: "sub", isLive: true, isShort: true)
        mock.subscriptionsResult = VideoGroup(
            title: "Subs", videos: [premiere, liveShort, video("s1", channel: "sub")])
        mock.playlistVideosResult = VideoGroup(videos: [premiere, liveShort, video("p1")])
        var layout = HomeLayout()
        layout.add(.playlist(id: "PL", title: "Mine"))
        let vm = TVHomeFeedViewModel(api: mock, layout: layout, localHistory: { [] })
        defer { vm.cancel() }
        func shown() -> [String] { vm.feed.featured.map(\.video.id) + vm.feed.rows.flatMap(\.videos).map(\.id) }
        await vm.updateAuthToken("token")
        await settle { shown().contains("p1") && shown().contains("x1") }
        #expect(shown().filter { $0 == "premiere" }.count == 2)
        #expect(shown().filter { $0 == "live" }.count == 2)

        vm.filter = FeedFilter(hidesLiveShorts: true, hidesPremieres: true)
        #expect(!shown().contains("premiere"))
        #expect(!shown().contains("live"))
        #expect(shown().contains("x1"))
        #expect(shown().contains("p1"))
    }

    @Test("Not interested removes the video from the page")
    func hideVideo() async {
        let vm = TVHomeFeedViewModel(api: signedInMock(), localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        // The observer subscribes when its task starts, so post until it has handled one.
        await waitForTasks {
            if !vm.feed.rows.flatMap(\.videos).contains(where: { $0.id == "s6" }) { return true }
            NotificationCenter.default.post(name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": "s6"])
            return false
        }

        let ids = vm.feed.featured.map(\.video.id) + vm.feed.rows.flatMap(\.videos).map(\.id)
        #expect(!ids.contains("s6"))
    }

    @Test("A refreshed token reloads Home after a load that failed with the expired one")
    func reloadAfterFailedLoad() async {
        let mock = signedInMock()
        mock.errorToThrow = APIError.httpError(401)
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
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
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        await vm.updateAuthToken("token2")
        await settle { false }
        #expect(mock.calls.filter { $0.method == "fetchSubscriptions" }.count == 1)
    }

    @Test("Another account reloads Home; after a sign-out without the account's rows")
    func accountChangeReloads() async {
        let mock = signedInMock()
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        vm.reloadForAccountChange(signedIn: true)
        await settle { mock.calls.filter { $0.method == "fetchSubscriptions" }.count == 2 }
        #expect(mock.calls.filter { $0.method == "fetchSubscriptions" }.count == 2)

        let homeLoads = mock.calls.filter { $0.method == "fetchHomeRows" }.count
        vm.reloadForAccountChange(signedIn: false)
        await settle { mock.calls.filter { $0.method == "fetchHomeRows" }.count > homeLoads && !vm.isLoading }
        #expect(mock.calls.filter { $0.method == "fetchSubscriptions" }.count == 2)
        #expect(!vm.feed.rows.contains { $0.kind == .playlists })
    }

    @Test("Recommended alternates YouTube's picks with picks for many watched videos, not just the last one")
    func recommendedMixesInHistoryPicks() async {
        let mock = signedInMock()
        mock.historyResult = VideoGroup(
            title: "History",
            videos: [
                video("h1", channel: "A"), video("h2", channel: "A"), video("short", channel: "S", short: true),
                video("h3", channel: "B"), video("h4", channel: "C"),
            ])
        mock.homeRowsResult = [
            VideoGroup(title: "Home", videos: ["r1", "r2", "h3", "r3", "r4", "r5"].map { video($0) })
        ]
        mock.relatedResults = [
            "h1": [video("h4", channel: "C"), video("a1"), video("a2")], "h2": [video("same-channel")],
            "short": [video("from-short")], "h3": [], "h4": [video("r5"), video("c1")],
        ]
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        // One watched video per channel takes turns (a1, c1, a2); h3 and h4 were watched already.
        // r1 and r2 are featured, and stay so when the history picks arrive.
        #expect(vm.feed.featured.filter { $0.source == .recommended }.map(\.video.id) == ["r1", "r2"])
        #expect(
            vm.feed.rows.first { $0.kind == .recommended }?.videos.map(\.id)
                == ["a1", "c1", "r3", "a2", "r4", "r5"])
    }

    @Test("When YouTube's feed ends, the remaining history picks come next, and cards already shown stay put")
    func recommendedContinuesWithHistoryPicks() async {
        let mock = signedInMock()
        mock.relatedResults = ["h1": (1...30).map { video("pick\($0)") }]
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }
        let recommended = { vm.feed.rows.first { $0.kind == .recommended }?.videos.map(\.id) ?? [] }
        await settle { false }
        let before = recommended()

        vm.loadMoreRecommended()
        await settle { recommended().count > before.count }
        #expect(recommended().starts(with: before))
        #expect(recommended().dropFirst(before.count).allSatisfy { $0.hasPrefix("pick") })
    }

    @Test("Without YouTube's feed, Recommended still shows the history picks")
    func recommendedWithoutYouTubeFeed() async {
        let mock = signedInMock()
        mock.homeRowsResult = []
        mock.relatedResults = ["h1": (1...10).map { video("pick\($0)") }]
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        let recommended = { vm.feed.rows.first { $0.kind == .recommended }?.videos ?? [] }
        await settle { !recommended().isEmpty }
        #expect(recommended().first?.id == "pick1")
    }

    @Test("With an age filter, Recommended loads on until enough recent videos show; without it, all are back")
    func recommendedAgeFilter() async {
        let mock = signedInMock()
        // One history pick in ten is recent.
        mock.relatedResults = [
            "h1": (1...200).map { index in
                var pick = video("\(index.isMultiple(of: 10) ? "new" : "old")\(index)")
                pick.publishedAt = Date(timeIntervalSinceNow: index.isMultiple(of: 10) ? -86_400 : -86_400 * 900)
                return pick
            }
        ]
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        let recommended = { vm.feed.rows.first { $0.kind == .recommended }?.videos.map(\.id) ?? [] }
        await vm.updateAuthToken("token")
        await settle { recommended().count >= TVHomeFeedViewModel.recommendedTarget }
        await settle { false }
        let unfiltered = recommended()

        vm.recommendedAge = .thirtyDays
        await settle { recommended().count >= 8 }
        #expect(recommended().count >= 8)
        #expect(recommended().allSatisfy { $0.hasPrefix("new") })

        vm.recommendedAge = .anyTime
        #expect(recommended().starts(with: unfiltered))
    }

    @Test("At most relatedSourceCount watched videos are looked up")
    func historyPickSourceLimit() async {
        let mock = signedInMock()
        let limit = TVHomeFeedViewModel.relatedSourceCount
        mock.historyResult = VideoGroup(
            title: "History", videos: (1...limit + 5).map { video("h\($0)", channel: "channel\($0)") })
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        let lookedUp = mock.calls.filter { $0.method == "fetchNextInfo" }.compactMap(\.args.first)
            .filter { $0.hasPrefix("h") }
        #expect(Set(lookedUp) == Set((1...limit).map { "h\($0)" }))
    }

    @Test("When YouTube's feed ends, Recommended continues with related videos, not trending")
    func recommendedContinuesWithRelatedBeforeTrending() async {
        let mock = signedInMock()
        mock.searchResult = VideoGroup(title: "Trending", videos: (1...10).map { video("t\($0)") })
        mock.relatedResults["r-sub"] = (1...10).map { video("more\($0)") }
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }
        let recommended = { vm.feed.rows.first { $0.kind == .recommended }?.videos.map(\.id) ?? [] }
        let before = recommended()

        // Related videos of the first recommendation (not of watch history) come first.
        vm.loadMoreRecommended()
        await settle { recommended().count > before.count }
        #expect(Array(recommended().dropFirst(before.count)).prefix(10) == ArraySlice((1...10).map { "more\($0)" }))
        #expect(!recommended().contains("t1"))
    }

    @Test("A fetch that adds nothing visible doesn't stop paging")
    func emptyFetchKeepsPaging() async {
        let mock = signedInMock()
        mock.relatedResults["r-sub"] = [video("r2")]  // already shown
        mock.relatedResults["r1"] = (1...8).map { video("next\($0)") }
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }
        let recommended = { vm.feed.rows.first { $0.kind == .recommended }?.videos.map(\.id) ?? [] }

        // Related of r-sub (nothing new), then related of r1.
        vm.loadMoreRecommended()
        await settle { recommended().contains("next8") }

        #expect(recommended().contains("next8"))
    }

    @Test("Continue Watching starts with this device's videos and their progress here")
    func continueWatchingUsesDeviceHistory() async {
        let mock = signedInMock()
        mock.historyResult = VideoGroup(
            title: "History", videos: [video("acc1", progress: 0.4), video("both", progress: 0.1)])
        let local = [video("dev1", progress: 0.5), video("both", progress: 0.6)]
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { local })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        let continueWatching = { vm.feed.rows.first { $0.kind == .continueWatching }?.videos ?? [] }
        await settle { continueWatching().count == 3 }

        #expect(continueWatching().map(\.id) == ["dev1", "both", "acc1"])
        #expect(continueWatching().first { $0.id == "both" }?.watchProgress == 0.6)
    }

    @Test("Back from the player, Continue Watching picks up the position saved as it closed")
    func refreshReadsProgressAgain() async {
        let mock = signedInMock()
        mock.historyResult = VideoGroup(title: "History", videos: [video("acc1", progress: 0.4)])
        let reads = ReadCounter()
        // The first read after closing still has the old position; the player's save lands after.
        let vm = TVHomeFeedViewModel(
            api: mock,
            localHistory: {
                reads.count += 1
                return [video("just", progress: reads.count >= 3 ? 0.5 : 0.01)]
            },
            positions: VideoStateStore(suiteName: "refresh-reads-again"))
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        let continueWatching = { vm.feed.rows.first { $0.kind == .continueWatching }?.videos ?? [] }
        await settle { vm.loadedAt != nil }
        #expect(continueWatching().map(\.id) == ["acc1"])

        vm.refreshContinueWatching()
        await settle { continueWatching().first?.id == "just" }
        #expect(continueWatching().map(\.id) == ["just", "acc1"])
    }

    @Test("A saved position puts the video in Continue Watching, wherever it was opened", arguments: ["dev1", "s1"])
    func savedPositionShows(id: String) async {
        let suite = "saved-position-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let positions = VideoStateStore(suiteName: suite)
        let vm = TVHomeFeedViewModel(
            api: signedInMock(),
            localHistory: { [self.video(id, progress: await positions.state(for: id)?.watchedFraction)] },
            positions: positions)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        let continueWatching = { vm.feed.rows.first { $0.kind == .continueWatching }?.videos.map(\.id) ?? [] }
        await settle { vm.loadedAt != nil && !vm.isLoading }
        #expect(!continueWatching().contains(id))

        await positions.save(videoId: id, position: 50, duration: 100)
        await settle { continueWatching().contains(id) }
        #expect(continueWatching().first == id)
        #expect(!vm.feed.featured.map(\.video.id).contains(id))
    }

    @Test("Merging keeps the account's progress when this device has none")
    func mergingFallsBackToAccountProgress() {
        let merged = TVHomeFeedViewModel.merging(
            local: [video("a")], account: [video("a", progress: 0.3), video("b", progress: 0.2)])
        #expect(merged.map(\.id) == ["a", "b"])
        #expect(merged.first?.watchProgress == 0.3)
    }
}

@MainActor
private final class ReadCounter {
    var count = 0
}
