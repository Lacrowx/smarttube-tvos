import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Related videos follow Home & Feeds")
@MainActor
struct RelatedVideosFilterTests {
    private let wanted = Video(id: "wanted", title: "Wanted", channelTitle: "Good", channelId: "UCgood")
    private let blocked = Video(id: "blocked", title: "Blocked", channelTitle: "Bad", channelId: "UCbad")

    @Test("A blocked channel's videos are neither shown nor played next, until it is unblocked")
    func blockedChannel() {
        let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
        vm.relatedVideos = [blocked, wanted]
        var settings = vm.settings
        settings.blockedChannels = ["UCbad": "Bad"]
        vm.updateSettings(settings)
        #expect(vm.relatedVideos.map(\.id) == ["wanted"])

        settings.blockedChannels = [:]
        vm.updateSettings(settings)
        #expect(vm.relatedVideos.map(\.id) == ["blocked", "wanted"])
    }

    @Test("Not interested and Don't recommend channel take the videos out of the open player", .timeLimit(.minutes(1)))
    func hiddenWhilePlaying() async {
        let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
        let other = Video(id: "other", title: "Other", channelTitle: "Good", channelId: "UCgood")
        vm.relatedVideos = [blocked, wanted, other]

        // The observers start on the next turn of the main actor: post until they listen.
        while vm.relatedVideos.count > 1 {
            NotificationCenter.default.post(
                name: .hideChannelFromFeed, object: nil, userInfo: ["channelId": "UCbad"])
            NotificationCenter.default.post(name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": "wanted"])
            await Task.yield()
        }

        #expect(vm.relatedVideos.map(\.id) == ["other"])
    }
}
