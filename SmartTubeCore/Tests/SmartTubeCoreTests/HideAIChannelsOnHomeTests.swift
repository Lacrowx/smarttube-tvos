import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - HideAIChannelsOnHomeTests
//
// The signed-in Home's videos have no channel ID: Home waits for the lookup before it shows them, so
// no card appears and goes away again. What the viewer chose stays.

@Suite("Hide AI Channels on Home")
@MainActor
struct HideAIChannelsOnHomeTests {
    private func video(_ id: String, channel: String, progress: Double? = nil) -> Video {
        Video(id: id, title: id, channelTitle: channel, watchProgress: progress)
    }

    private func settle(until condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { await Task.yield() }
    }

    private func mock() -> MockInnerTubeAPI {
        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("sub", channel: "Slop")])
        mock.historyResult = VideoGroup(title: "History", videos: [video("watched", channel: "Slop", progress: 0.5)])
        mock.homeRowsResult = [
            VideoGroup(title: "Home", videos: [video("slop", channel: "Slop"), video("fine", channel: "Fine")])
        ]
        mock.channelVideosResult = VideoGroup(title: "", videos: [video("own", channel: "Slop")])
        mock.searchResult = VideoGroup(
            title: "", videos: [video("found", channel: "Slop"), video("other", channel: "Fine")])
        return mock
    }

    private func ids(_ kind: HomeRowSource, _ feed: HomeFeed) -> [String]? {
        feed.rows.first { $0.source == kind }?.videos.map(\.id)
    }

    @Test("The first paint already lacks the channels looked up for it; subscriptions and history keep theirs")
    func firstPaint() async {
        let vm = TVHomeFeedViewModel(api: mock(), localHistory: { [] }, lookUpAIChannels: { _ in ["name:Slop"] })
        defer { vm.cancel() }
        vm.showFeatured = false
        await vm.updateAuthToken("token")
        await settle { vm.loadedAt != nil }
        #expect(ids(.builtIn(.recommended), vm.feed) == ["fine"])
        #expect(ids(.builtIn(.subscriptions), vm.feed) == ["sub"])
        #expect(ids(.builtIn(.continueWatching), vm.feed) == ["watched"])
    }

    @Test("The picks after the watch history are looked up too")
    func historyPicks() async {
        let mock = mock()
        mock.homeRowsResult = [VideoGroup(title: "Home", videos: [video("fine", channel: "Fine")])]
        mock.relatedResults = ["watched": [video("slop", channel: "Slop"), video("pick", channel: "Other")]]
        var matches: Set<String> = []
        let vm = TVHomeFeedViewModel(
            api: mock, localHistory: { [] },
            lookUpAIChannels: { videos in
                if videos.contains(where: { $0.channelTitle == "Slop" }) { matches = ["name:Slop"] }
                return matches
            })
        defer { vm.cancel() }
        vm.showFeatured = false
        await vm.updateAuthToken("token")
        await settle { ids(.builtIn(.recommended), vm.feed)?.contains("pick") == true }
        #expect(ids(.builtIn(.recommended), vm.feed) == ["fine", "pick"])
    }

    @Test("Turned on later, the videos already there are looked up")
    func turnedOnLater() async {
        var matches: Set<String> = []
        let vm = TVHomeFeedViewModel(api: mock(), localHistory: { [] }, lookUpAIChannels: { _ in matches })
        defer { vm.cancel() }
        vm.showFeatured = false
        await vm.updateAuthToken("token")
        await settle { ids(.builtIn(.recommended), vm.feed) == ["slop", "fine"] }
        #expect(ids(.builtIn(.recommended), vm.feed) == ["slop", "fine"])

        matches = ["UClisted", "name:Slop"]
        vm.filter = FeedFilter(aiChannels: ["UClisted"])
        await settle { ids(.builtIn(.recommended), vm.feed) == ["fine"] }
        #expect(ids(.builtIn(.recommended), vm.feed) == ["fine"])
    }

    @Test("The viewer's own channel row keeps its videos, a topic row doesn't")
    func ownRows() {
        let channel = HomeRowSource.channel(id: "UCslop", title: "Slop")
        let topic = HomeRowSource.topic("cats", order: .newest)
        let videos = [video("a", channel: "Slop"), video("b", channel: "Fine")]
        let feed = HomeFeedComposer.compose(
            HomeFeedInput(
                isSignedIn: false, rows: [channel, topic], ownRowVideos: [channel.id: videos, topic.id: videos],
                filter: FeedFilter(aiChannels: ["name:Slop"])))
        #expect(ids(channel, feed) == ["a", "b"])
        #expect(ids(topic, feed) == ["b"])
    }
}
