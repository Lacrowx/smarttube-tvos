import Foundation
import Testing

@testable import SmartTubeCore

/// The Videos tab's cards don't name the channel they are all from. Whoever asked for them knows it.
@Suite("A channel's videos carry its name")
@MainActor
struct ChannelVideosNameTests {
    private let unnamed = VideoGroup(
        videos: [Video(id: "a", title: "A", channelTitle: "")], nextPageToken: "p2")

    @Test("Channel page: on the first page and the later ones")
    func channelPage() async {
        let mock = MockInnerTubeAPI()
        mock.channelResult = (Channel(id: "UCc", title: "C"), VideoGroup())
        mock.channelVideosResult = unnamed
        mock.channelVideosPagesByToken = [
            "p2": VideoGroup(videos: [Video(id: "b", title: "B", channelTitle: "")])
        ]
        let vm = ChannelViewModel(api: mock)
        await vm.loadAsync(channelId: "UCc")
        await vm.loadMoreAsync()

        #expect(vm.videos.map(\.id) == ["a", "b"])
        #expect(vm.videos.map(\.channelTitle) == ["C", "C"])
        #expect(vm.videos.map(\.channelId) == ["UCc", "UCc"])
    }

    @Test("Channel page without a Videos tab: on Home's videos and Shorts")
    func homeOnly() async {
        let mock = MockInnerTubeAPI()
        mock.channelResult = (
            Channel(id: "UCc", title: "C"),
            VideoGroup(videos: [Video(id: "s", title: "S", channelTitle: "", isShort: true)])
        )
        mock.channelVideosResult = VideoGroup()
        let vm = ChannelViewModel(api: mock)
        await vm.loadAsync(channelId: "UCc")

        #expect(vm.videos.map(\.channelTitle) == ["C"])
        #expect(vm.shorts.map(\.channelId) == ["UCc"])
    }

    @Test("A name the answer does give stays")
    func keepsGivenName() async {
        let mock = MockInnerTubeAPI()
        mock.channelResult = (Channel(id: "UCc", title: "C"), VideoGroup())
        mock.channelVideosResult = VideoGroup(
            videos: [Video(id: "a", title: "A", channelTitle: "Guest", channelId: "UCg")])
        let vm = ChannelViewModel(api: mock)
        await vm.loadAsync(channelId: "UCc")

        #expect(vm.videos.map(\.channelTitle) == ["Guest"])
        #expect(vm.videos.map(\.channelId) == ["UCg"])
    }
}
