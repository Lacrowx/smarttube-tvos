import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - BlockedChannelsTests
//
// "Don't Recommend Channel" keeps the channel in `AppSettings.blockedChannels`; the feeds leave
// its videos out on every load, signed in or out.

@Suite("Blocked channels")
struct BlockedChannelsTests {

    private func video(_ id: String, channel: String?) -> Video {
        Video(id: id, title: id, channelTitle: channel ?? "", channelId: channel)
    }

    @Test("Videos of a blocked channel are left out; videos without a channel ID stay")
    func filter() {
        let videos = [video("a", channel: "UC1"), video("b", channel: "UC2"), video("c", channel: nil)]
        #expect(FeedFilter(blockedChannelIDs: ["UC1"]).apply(videos).map(\.id) == ["b", "c"])
        #expect(FeedFilter().apply(videos).map(\.id) == ["a", "b", "c"])
    }

    @Test("A channel blocked by @handle stays blocked now that feeds give its ID")
    func blockedByHandle() {
        var settings = AppSettings()
        settings.blockedChannels = ["@one": "One", "UC2": "Two", "@empty": ""]
        let videos = [
            Video(id: "a", title: "a", channelTitle: "One", channelId: "UC1"),
            Video(id: "b", title: "b", channelTitle: "Two", channelId: "UCother"),
            Video(id: "c", title: "c", channelTitle: "", channelId: "UC3"),
        ]
        #expect(FeedFilter(settings, for: .home).apply(videos).map(\.id) == ["b", "c"])
    }

    @Test("A video without a channel ID goes by its channel's name; one with another ID doesn't")
    func withoutChannelID() {
        var settings = AppSettings()
        settings.blockedChannels = ["UC1": "One", "UC2": ""]
        let videos = [
            Video(id: "a", title: "a", channelTitle: "One"),
            Video(id: "b", title: "b", channelTitle: "One", channelId: "UCother"),
            Video(id: "c", title: "c", channelTitle: ""),
        ]
        #expect(FeedFilter(settings, for: .home).apply(videos).map(\.id) == ["b", "c"])
    }

    @Test("Home leaves a blocked channel out of every row and the featured strip")
    func home() {
        let blocked = "UC-blocked"
        let feed = HomeFeedComposer.compose(
            HomeFeedInput(
                subscriptions: [video("s-blocked", channel: blocked), video("s1", channel: "sub")],
                recommendations: [video("r-blocked", channel: blocked), video("r1", channel: "other")],
                history: [Video(id: "h-blocked", title: "h", channelTitle: "", channelId: blocked, watchProgress: 0.5)],
                shorts: [Video(id: "x-blocked", title: "x", channelTitle: "", channelId: blocked, isShort: true)],
                isSignedIn: true,
                filter: FeedFilter(blockedChannelIDs: [blocked])))
        let ids = feed.featured.map(\.video.id) + feed.rows.flatMap(\.videos).map(\.id)
        #expect(ids.sorted() == ["r1", "s1"])
    }
}
