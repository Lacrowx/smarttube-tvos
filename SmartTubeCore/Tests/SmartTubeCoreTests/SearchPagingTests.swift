import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - SearchPagingTests
//
// The results grid asks for the next page only when a page adds a card. A search page can add
// none: date-filtered searches often answer with videos already listed, and with Hide Shorts
// on a page can be all Shorts. The search then fetches on by itself.

@Suite("SearchViewModel — paging past pages that add no card")
@MainActor
struct SearchPagingTests {

    private func video(_ id: String, short: Bool = false) -> Video {
        Video(id: id, title: id, channelTitle: "c", isShort: short)
    }

    private func group(_ videos: [Video], next: String? = nil) -> VideoGroup {
        VideoGroup(title: "Search", videos: videos, nextPageToken: next)
    }

    private func searchTokens(_ mock: MockInnerTubeAPI) -> [String] {
        mock.calls.filter { $0.method == "search" }.compactMap(\.args.last)
    }

    private func viewModel(_ mock: MockInnerTubeAPI) -> SearchViewModel {
        SearchViewModel(api: mock, historyStore: SearchHistoryStore(suiteName: scratchSuiteName("test")))
    }

    private func searchAndLoadMore(_ vm: SearchViewModel) async {
        vm.query = "q"
        vm.search(recordHistory: false)
        await vm.searchTask?.value
        vm.loadMore()
        await vm.searchTask?.value
    }

    @Test("a page of videos already listed fetches on to the next one")
    func skipsPageOfRepeats() async {
        let mock = MockInnerTubeAPI()
        mock.searchResult = group([video("v1"), video("v2")], next: "p2")
        mock.searchPagesByToken = [
            "p2": group([video("v1"), video("v2")], next: "p3"),
            "p3": group([video("v3")]),
        ]
        let vm = viewModel(mock)

        await searchAndLoadMore(vm)

        #expect(vm.displayedResults.map(\.id) == ["v1", "v2", "v3"])
        #expect(searchTokens(mock) == ["nil", "p2", "p3"])
    }

    @Test("with Hide Shorts, a page of nothing but Shorts fetches on to the next one")
    func skipsPageOfHiddenShorts() async {
        let mock = MockInnerTubeAPI()
        mock.searchResult = group([video("v1")], next: "p2")
        mock.searchPagesByToken = [
            "p2": group([video("s1", short: true), video("s2", short: true)], next: "p3"),
            "p3": group([video("v3")], next: "p4"),
        ]
        let vm = viewModel(mock)
        vm.feedFilter = FeedFilter(hidesShorts: true)

        await searchAndLoadMore(vm)

        #expect(vm.displayedResults.map(\.id) == ["v1", "v3"])
        #expect(searchTokens(mock) == ["nil", "p2", "p3"])
    }

    @Test("with Hide Shorts, a first page of nothing but Shorts fetches on")
    func skipsHiddenFirstPage() async {
        let mock = MockInnerTubeAPI()
        mock.searchResult = group([video("s1", short: true)], next: "p2")
        mock.searchPagesByToken = ["p2": group([video("v2")])]
        let vm = viewModel(mock)
        vm.feedFilter = FeedFilter(hidesShorts: true)
        vm.query = "q"

        vm.search(recordHistory: false)
        await vm.searchTask?.value

        #expect(vm.displayedResults.map(\.id) == ["v2"])
    }

    @Test("a page that adds a playlist but no video fetches on, as only the video grid asks for pages")
    func skipsPageAddingOnlyAPlaylist() async {
        let mock = MockInnerTubeAPI()
        mock.searchResult = group([video("v1")], next: "p2")
        var playlistOnly = group([video("v1")], next: "p3")
        playlistOnly.playlists = [PlaylistInfo(id: "PLp", title: "P")]
        mock.searchPagesByToken = ["p2": playlistOnly, "p3": group([video("v3")])]
        let vm = viewModel(mock)

        await searchAndLoadMore(vm)

        #expect(vm.displayedResults.map(\.id) == ["v1", "v3"])
        #expect(searchTokens(mock) == ["nil", "p2", "p3"])
    }

    @Test("a page that adds the first video stops there, as the new video grid asks for pages")
    func stopsWhenVideosFirstAppear() async {
        let mock = MockInnerTubeAPI()
        var channelOnly = group([], next: "p2")
        channelOnly.channels = [Channel(id: "UCc", title: "C")]
        mock.searchResult = channelOnly
        mock.searchPagesByToken = ["p2": group([video("v2")], next: "p3")]
        let vm = viewModel(mock)

        await searchAndLoadMore(vm)

        #expect(searchTokens(mock) == ["nil", "p2"])
    }

    @Test("with Hide Shorts, a search for the Shorts type still shows its Shorts")
    func shortsTypeShowsShortsDespiteHideShorts() async {
        let mock = MockInnerTubeAPI()
        mock.searchResult = group([video("s1", short: true), video("s2", short: true)], next: "p2")
        let vm = viewModel(mock)
        vm.feedFilter = FeedFilter(hidesShorts: true)
        vm.query = "q"

        vm.applyFilter(SearchFilter(type: .shorts))
        await vm.searchTask?.value

        #expect(vm.displayedResults.map(\.id) == ["s1", "s2"])
        #expect(searchTokens(mock) == ["nil"])
    }

    @Test("pages that add no card fetch on at most five in a row")
    func stopsAfterLimit() async {
        let mock = MockInnerTubeAPI()
        mock.searchResult = group([video("v1")], next: "loop")
        mock.searchPagesByToken = ["loop": group([video("v1")], next: "loop")]
        let vm = viewModel(mock)

        await searchAndLoadMore(vm)

        #expect(searchTokens(mock).count == 1 + VideoPaging.maxHiddenPagesInARow)
        #expect(!vm.isLoading)
    }

    @Test("Hide AI Channels: a page's channels are looked up before it shows")
    func looksUpAIChannels() async {
        let mock = MockInnerTubeAPI()
        mock.searchResult = group([
            Video(id: "v1", title: "v1", channelTitle: "Slop and Fine"),
            Video(id: "v2", title: "v2", channelTitle: "Fine"),
        ])
        let vm = SearchViewModel(
            api: mock, historyStore: SearchHistoryStore(suiteName: scratchSuiteName("test")),
            lookUpAIChannels: { _ in ["name:Slop and Fine"] })
        vm.query = "q"
        vm.search(recordHistory: false)
        await vm.searchTask?.value
        #expect(vm.displayedResults.map(\.id) == ["v2"])
    }
}
