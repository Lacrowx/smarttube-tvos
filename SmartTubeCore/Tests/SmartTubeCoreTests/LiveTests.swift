import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - LiveTests
//
// The Live page: YouTube's Live channel as rows, and the live streams of the account's subscriptions.

@Suite("Live page")
@MainActor
struct LiveTests {

    private func stream(_ id: String, channel: String? = nil, isShort: Bool = false) -> Video {
        Video(id: id, title: id, channelTitle: "", channelId: channel, isLive: true, isShort: isShort)
    }

    private func mock() -> MockInnerTubeAPI {
        let mock = MockInnerTubeAPI()
        mock.liveResult = [
            LiveShelf(kind: .liveNow, videos: [stream("a", channel: "UC1"), stream("b")]),
            LiveShelf(kind: .news, videos: [stream("b"), stream("c")]),
        ]
        mock.subscriptionsResult = VideoGroup(videos: [
            Video(id: "upload", title: "", channelTitle: ""), stream("s"), stream("a", channel: "UC1"),
        ])
        return mock
    }

    private func shown(_ vm: LiveViewModel) -> [LiveShelf.Kind: [String]] {
        Dictionary(uniqueKeysWithValues: vm.displayedShelves.map { ($0.kind, $0.videos.map(\.id)) })
    }

    private func loaded(_ mock: MockInnerTubeAPI, token: String? = nil) async -> LiveViewModel {
        let vm = LiveViewModel(api: mock, region: "DE")
        await vm.updateAuthToken(token)
        await vm.loadTask?.value
        return vm
    }

    // MARK: The answer

    @Test("YouTube's shelves of live streams become rows, without recordings and what is still to come")
    func parsesShelves() async throws {
        func item(_ id: String, _ style: String) -> String {
            """
            {"richItemRenderer":{"content":{"videoRenderer":{"videoId":"\(id)","title":{"simpleText":"T"},
            "thumbnail":{"thumbnails":[{"url":"https://example.invalid/a.jpg"}]},
            "thumbnailOverlays":[{"thumbnailOverlayTimeStatusRenderer":{"style":"\(style)"}}]}}}}
            """
        }
        func shelf(_ title: String, _ items: String...) -> String {
            """
            {"richSectionRenderer":{"content":{"richShelfRenderer":{"title":{"runs":[{"text":"\(title)"}]},
            "contents":[\(items.joined(separator: ","))]}}}}
            """
        }
        let shelves = [
            shelf("Live Now", item("video000001", "LIVE")),
            shelf("Recent Live Streams", item("video000002", "DEFAULT")),
            shelf("Upcoming Live Streams", item("video000003", "LIVE")),
            shelf("Live Now - News", item("video000004", "UPCOMING"), item("video000005", "LIVE")),
        ]
        let answer = #"{"contents":{"richGridRenderer":{"contents":[\#(shelves.joined(separator: ","))]}}}"#
        let live = try await answeringAPI(ResponseJournal(folder: nil), answer: answer).fetchLive(region: "DE")
        #expect(live.map(\.kind) == [.liveNow, .news])
        #expect(live.map { $0.videos.map(\.id) } == [["video000001"], ["video000005"]])
    }

    // MARK: The page

    @Test("Signed in, the subscriptions' streams come first, and a stream is only in the first row that has it")
    func subscriptionsFirst() async {
        let vm = await loaded(mock(), token: "token")
        #expect(vm.displayedShelves.map(\.kind) == [.subscriptions, .liveNow, .news])
        #expect(shown(vm) == [.subscriptions: ["s", "a"], .liveNow: ["b"], .news: ["c"]])
    }

    @Test("Signed out, only YouTube's rows show, and no subscriptions are asked for")
    func signedOut() async {
        let mock = mock()
        let vm = await loaded(mock)
        #expect(shown(vm) == [.liveNow: ["a", "b"], .news: ["c"]])
        #expect(!mock.calls.contains { $0.method == "fetchSubscriptions" })
    }

    @Test("Blocked channels and live Shorts are left out as Settings say; an empty row goes")
    func filter() async {
        let mock = mock()
        mock.liveResult.append(LiveShelf(kind: .sports, videos: [stream("short", isShort: true)]))
        let vm = await loaded(mock)
        var settings = AppSettings()
        settings.hideLiveShorts = true
        vm.filter = FeedFilter(settings, for: .live)
        #expect(shown(vm) == [.liveNow: ["a", "b"], .news: ["c"]])
        vm.filter.blockedChannelIDs = ["UC1"]
        #expect(shown(vm) == [.liveNow: ["b"], .news: ["c"]])
    }

    @Test("Hide AI Channels leaves the channels out of YouTube's rows, not of the subscriptions'")
    func aiChannels() async {
        let mock = mock()
        mock.subscriptionsResult = VideoGroup(videos: [stream("s", channel: "UC1")])
        let vm = await loaded(mock, token: "token")
        vm.filter = FeedFilter(AppSettings(), for: .live, aiChannels: ["UC1"])
        #expect(shown(vm) == [.subscriptions: ["s"], .liveNow: ["b"], .news: ["c"]])
    }

    @Test("A failed reload keeps the rows; the next visit tries again, though the rows are fresh")
    func failedReload() async {
        let mock = mock()
        let vm = await loaded(mock)
        mock.liveError = APIError.unavailable("live")
        vm.load()
        await vm.loadTask?.value
        #expect(vm.error != nil)
        #expect(shown(vm) == [.liveNow: ["a", "b"], .news: ["c"]])

        mock.liveError = nil
        vm.refreshIfStale()
        await vm.loadTask?.value
        #expect(vm.error == nil)
        let requests = mock.calls.count
        vm.refreshIfStale()
        await vm.loadTask?.value
        #expect(mock.calls.count == requests, "Fresh rows were loaded again")
    }

    @Test("Another region loads at once, and the old one's rows don't stay, not even when that fails")
    func otherRegion() async {
        let mock = mock()
        let vm = await loaded(mock, token: "token")
        mock.liveError = APIError.unavailable("live")
        vm.region = "FR"
        await vm.loadTask?.value
        #expect(mock.calls.filter { $0.method == "fetchLive" }.map(\.args) == [["DE"], ["FR"]])
        #expect(shown(vm) == [.subscriptions: ["s", "a"]])
    }

    @Test("The region is the viewer's choice, else the Apple TV's, else the US where YouTube has none")
    func regionCode() {
        #expect(LiveRegion.code(chosen: "FR", device: "DE") == "FR")
        #expect(LiveRegion.code(chosen: nil, device: "DE") == "DE")
        #expect(LiveRegion.code(chosen: nil, device: "VA") == "US")
        #expect(LiveRegion.code(chosen: nil, device: nil) == "US")
    }

    @Test("When YouTube's list fails, the subscriptions' streams still show")
    func onlySubscriptions() async {
        let mock = mock()
        mock.liveError = APIError.unavailable("live")
        let vm = await loaded(mock, token: "token")
        #expect(shown(vm) == [.subscriptions: ["s", "a"]])
    }
}
