import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - TopShelfTests

@Suite("Top Shelf")
@MainActor
struct TopShelfTests {
    private func video(_ id: String, short: Bool = false, progress: Double? = nil) -> Video {
        Video(id: id, title: id, channelTitle: "c", isShort: short, watchProgress: progress)
    }

    private func settle(until condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { await Task.yield() }
    }

    private func mock() -> MockInnerTubeAPI {
        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(
            title: "Subs", videos: [video("s1"), video("short", short: true), video("s2"), video("h1", progress: 0.5)])
        mock.homeRowsResult = [VideoGroup(title: "Home", videos: [video("r1"), video("r2")])]
        mock.historyResult = VideoGroup(
            title: "History", videos: [video("h1", progress: 0.5), video("done", progress: 1)])
        return mock
    }

    private func viewModel(
        _ api: MockInnerTubeAPI? = nil, layout: HomeLayout = HomeLayout(),
        _ change: (inout TopShelfLayout) -> Void = { _ in }
    ) -> TVHomeFeedViewModel {
        let vm = TVHomeFeedViewModel(api: api ?? mock(), layout: layout, localHistory: { [] })
        change(&vm.topShelf)
        return vm
    }

    private func ids(_ vm: TVHomeFeedViewModel) -> [HomeRowKind?: [String]]? {
        vm.topShelfRows.map { rows in
            Dictionary(uniqueKeysWithValues: rows.map { ($0.source?.kind, $0.videos.map(\.id)) })
        }
    }

    // MARK: Rows

    @Test("Continue Watching and the subscriptions, with the videos Home features")
    func rows() async {
        let vm = viewModel()
        defer { vm.cancel() }
        #expect(vm.topShelfRows == nil, "nothing has loaded: the last Top Shelf stays")
        await vm.updateAuthToken("token")
        await settle { vm.loadedAt != nil }
        #expect(vm.feed.featured.map(\.video.id).contains("s1"))
        #expect(ids(vm) == [.continueWatching: ["h1"], .subscriptions: ["s1", "s2"]])
    }

    @Test("The chosen rows, in Home's order, whether Home shows them or not")
    func chosenRows() async {
        let topic = HomeRowSource.topic("Cooking", order: .newest)
        var layout = HomeLayout()
        layout.add(topic)
        layout.setOn(false, for: topic)
        layout.setOn(false, for: .builtIn(.subscriptions))
        let mock = mock()
        mock.searchResult = VideoGroup(videos: [video("t1")])
        let vm = viewModel(mock, layout: layout) { $0.rows = ["subscriptions", topic.id, "shorts", "playlists"] }
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.topShelfRows?.count == 2 }
        #expect(vm.topShelfRows?.map(\.source) == [.builtIn(.subscriptions), topic])
        #expect(vm.topShelfRows?.map { $0.videos.map(\.id) } == [["s1", "s2", "h1"], ["t1"]])
        #expect(!vm.feed.rows.map(\.source).contains(topic))

        vm.topShelf.rows = []
        #expect(vm.topShelfRows == [])
    }

    @Test("Choosing one of the viewer's rows that Home doesn't show loads it")
    func choosingLoadsRow() async {
        let channel = HomeRowSource.channel(id: "UC1", title: "One")
        var layout = HomeLayout()
        layout.add(channel)
        layout.setOn(false, for: channel)
        let mock = mock()
        mock.channelVideosResult = VideoGroup(videos: [video("c1")])
        let vm = viewModel(mock, layout: layout)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.loadedAt != nil }
        vm.topShelf.rows = [channel.id]
        await settle { vm.topShelfRows?.isEmpty == false }
        #expect(vm.topShelfRows?.map { $0.videos.map(\.id) } == [["c1"]])
    }

    @Test("One of the viewer's rows stays in the Top Shelf when it is edited")
    func editedRow() {
        var settings = AppSettings()
        let old = HomeRowSource.topic("Cooking", order: .newest)
        let new = HomeRowSource.topic("Baking", order: .newest)
        settings.setOnHome(true, old)
        settings.tvTopShelf.rows = [old.id]
        settings.tvTopShelf.setSpot(1, to: old)
        settings.editOnHome(old, to: new, name: "")
        #expect(settings.tvTopShelf.rows == [new.id])
        #expect(settings.tvTopShelf.spots(in: settings.tvHomeLayout)[1] == new)
        settings.tvTopShelf.rows = []
        settings.editOnHome(new, to: old, name: "")
        #expect(settings.tvTopShelf.rows == [])
    }

    @Test("The mixed row takes a video from each spot's row in turn, and the next one's when a row has none left")
    func mixedRow() async {
        let mock = mock()
        mock.homeRowsResult = [VideoGroup(title: "Home", videos: (1...4).map { video("r\($0)") })]
        let vm = viewModel(mock) { $0.isMixed = true }
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.loadedAt != nil }
        #expect(vm.topShelfRows?.map(\.source) == [nil])
        #expect(vm.topShelfRows?.first?.videos.map(\.id) == ["r1", "h1", "s1", "r2", "s2", "r3", "r4"])

        vm.topShelf.setSpot(0, to: .builtIn(.subscriptions))
        vm.topShelf.setSpot(1, to: .builtIn(.subscriptions))
        vm.topShelf.setSpot(2, to: .builtIn(.recommended))
        #expect(vm.topShelfRows?.first?.videos.map(\.id) == ["s1", "s2", "r1", "h1", "r2", "r3", "r4"])
    }

    @Test("The spot of a row removed from Home is the app's own again")
    func removedSpot() {
        var settings = AppSettings()
        let channel = HomeRowSource.channel(id: "UC1", title: "One")
        settings.setOnHome(true, channel)
        settings.tvTopShelf.setSpot(1, to: channel)
        #expect(
            settings.tvTopShelf.spots(in: settings.tvHomeLayout)
                == [.builtIn(.recommended), channel, .builtIn(.subscriptions)])
        settings.setOnHome(false, channel)
        #expect(
            settings.tvTopShelf.spots(in: settings.tvHomeLayout)
                == [.builtIn(.recommended), .builtIn(.continueWatching), .builtIn(.subscriptions)])
    }

    @Test("Signing out empties it at once")
    func signedOut() async {
        let vm = viewModel()
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.loadedAt != nil }
        vm.reloadForAccountChange(signedIn: false)
        #expect(vm.topShelfRows == [])
        await settle { !vm.isLoading }
        #expect(vm.topShelfRows == [])
    }

    // MARK: Snapshot

    @Test("A saved snapshot is what the extension reads; the next one replaces it")
    func savedSnapshot() throws {
        let service = "test-topshelf-\(UUID().uuidString)"
        defer {
            SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service] as CFDictionary)
        }
        #expect(TopShelfSnapshot.load(service: service) == nil)
        for title in ["First", "Second"] {
            let row = TopShelfRow(
                source: .builtIn(.subscriptions), videos: (1...20).map { video("v\($0)", progress: 0.25) })
            TopShelfSnapshot([row], rowTitle: { _ in title }, videoTitle: { "Title of \($0.id)" }).save(
                service: service)
            let saved = try #require(TopShelfSnapshot.load(service: service)?.rows.first)
            #expect(saved.title == title)
            #expect(saved.items.count == 12)
            #expect(saved.items.first?.videoID == "v1")
            #expect(saved.items.first?.title == "Title of v1")
            #expect(saved.items.first?.watchProgress == 0.25)
            #expect(saved.items.first?.imageURL?.absoluteString == "https://i.ytimg.com/vi/v1/mqdefault.jpg")
        }
    }

    @Test("A video's line has its channel, and its age when the Top Shelf is shown, in the app's language")
    func label() throws {
        let published = Date(timeIntervalSince1970: 1_700_000_000)
        func item(channel: String = "Channel", live: Bool = false, publishedAt: Date?) throws -> TopShelfSnapshot.Item {
            let video = Video(id: "v", title: "", channelTitle: channel, publishedAt: publishedAt, isLive: live)
            let row = TopShelfRow(source: .builtIn(.subscriptions), videos: [video])
            let snapshot = TopShelfSnapshot([row], rowTitle: { _ in "" }, videoTitle: { _ in "Title" })
            return try #require(snapshot.rows.first?.items.first)
        }
        let english = Locale(identifier: "en_US")
        let german = Locale(identifier: "de_DE")
        let inTwoHours = published.addingTimeInterval(7_200)
        let video = try item(publishedAt: published)
        #expect(video.label(locale: english, now: inTwoHours) == "Title · Channel · 2 hours ago")
        #expect(video.label(locale: german, now: inTwoHours) == "Title · Channel · vor 2 Stunden")
        #expect(
            video.label(locale: english, now: published.addingTimeInterval(3 * 86_400))
                == "Title · Channel · 3 days ago")
        #expect(
            try item(live: true, publishedAt: published).label(locale: english, now: inTwoHours) == "Title · Channel")
        #expect(try item(channel: "", publishedAt: nil).label(locale: english, now: inTwoHours) == "Title")
        #expect(
            TopShelfSnapshot([], locale: german, rowTitle: { _ in "" }, videoTitle: { _ in "" }).localeIdentifier
                == "de_DE")
    }

    // MARK: Links

    @Test("A video's link leads back to it")
    func link() throws {
        let url = try #require(VideoLink.url(videoID: "-abc_DEF123"))
        #expect(url.absoluteString == "smarttube://video/-abc_DEF123")
        #expect(VideoLink.videoID(in: url) == "-abc_DEF123")
    }

    @Test(
        "Other links open nothing",
        arguments: [
            "smarttube://video/", "smarttube://video/short", "smarttube://video/-abc_DEF1234",
            "smarttube://video/-abc_DEF123/x", "smarttube://video/-abc_DEF12%2F", "smarttube://channel/-abc_DEF123",
            "https://video/-abc_DEF123",
        ])
    func otherLinks(link: String) throws {
        #expect(VideoLink.videoID(in: try #require(URL(string: link))) == nil)
    }
}
