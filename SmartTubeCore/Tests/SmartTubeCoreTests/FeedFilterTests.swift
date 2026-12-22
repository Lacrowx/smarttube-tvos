import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - FeedFilterTests
//
// `FeedFilter`: each setting leaves out its videos, and which settings each feed follows.

@Suite("Feed filter")
struct FeedFilterTests {

    private let regular = Video(id: "v", title: "v", channelTitle: "c", channelId: "UCa")
    private let short = Video(id: "s", title: "s", channelTitle: "c", channelId: "UCa", isShort: true)
    private let liveShort = Video(
        id: "ls", title: "ls", channelTitle: "c", channelId: "UCa", isLive: true, isShort: true)
    private let premiere = Video(id: "p", title: "p", channelTitle: "c", channelId: "UCa", isUpcoming: true)
    private let blocked = Video(id: "b", title: "b", channelTitle: "x", channelId: "UCblocked")
    private let noChannel = Video(id: "n", title: "n", channelTitle: "x")

    private var all: [Video] { [regular, short, liveShort, premiere, blocked, noChannel] }

    private func settings() -> AppSettings {
        var settings = AppSettings()
        settings.hideShorts = true
        settings.hideLiveShorts = true
        settings.hideVideoPremieres = true
        settings.blockedChannels = ["UCblocked": "Blocked"]
        return settings
    }

    @Test("an empty filter shows everything, in order")
    func emptyFilter() {
        #expect(FeedFilter().apply(all).map(\.id) == all.map(\.id))
    }

    @Test("each setting leaves out its own videos")
    func eachSetting() {
        #expect(FeedFilter(hidesShorts: true).apply(all).map(\.id) == ["v", "p", "b", "n"])
        #expect(FeedFilter(hidesLiveShorts: true).apply(all).map(\.id) == ["v", "s", "p", "b", "n"])
        #expect(FeedFilter(hidesPremieres: true).apply(all).map(\.id) == ["v", "s", "ls", "b", "n"])
        #expect(
            FeedFilter(blockedChannelIDs: ["UCblocked"]).apply(all).map(\.id) == ["v", "s", "ls", "p", "n"])
    }

    @Test(
        "Search, Library Subscriptions, Home and related videos follow every setting",
        arguments: [FeedFilter.Feed.search, .subscriptions, .home, .related])
    func everySetting(feed: FeedFilter.Feed) {
        #expect(FeedFilter(settings(), for: feed).apply(all).map(\.id) == ["v", "n"])
    }

    @Test("The AI channels are left out of what YouTube suggests, not of what the viewer chose")
    func aiChannels() {
        let filter = { FeedFilter(AppSettings(), for: $0, aiChannels: ["UCblocked"]) }
        for feed in [FeedFilter.Feed.search, .home, .live, .related] {
            #expect(filter(feed).apply(all).map(\.id) == ["v", "s", "ls", "p", "n"])
        }
        for feed in [FeedFilter.Feed.subscriptions, .history, .playlists, .playlist, .channelVideos] {
            #expect(filter(feed).apply(all).map(\.id) == all.map(\.id))
        }
    }

    @Test(
        "Hide Live Shorts alone follows Hide Shorts to every feed",
        arguments: [
            FeedFilter.Feed.search, .subscriptions, .home, .related, .playlists, .playlist, .channelVideos,
        ])
    func liveShortsAlone(feed: FeedFilter.Feed) {
        var settings = AppSettings()
        settings.hideLiveShorts = true
        #expect(FeedFilter(settings, for: feed).apply(all).map(\.id) == ["v", "s", "p", "b", "n"])
    }

    @Test("History shows what was watched, whatever the settings")
    func history() {
        #expect(FeedFilter(settings(), for: .history).apply(all).map(\.id) == all.map(\.id))
    }

    @Test("Playlists and a channel's Videos tab: no Shorts, but premieres and blocked channels")
    func playlistsAndChannel() {
        for feed in [FeedFilter.Feed.playlists, .playlist, .channelVideos] {
            #expect(FeedFilter(settings(), for: feed).apply(all).map(\.id) == ["v", "p", "b", "n"])
        }
    }
}

// MARK: - Near-end paging

@Suite("Grid near-end paging")
struct GridNearEndPagingTests {

    @Test("the last two lines of a grid ask for more, earlier lines don't")
    func lastTwoLines() {
        // 10 videos, 4 a line: lines start at 0, 4 and 8.
        #expect(!VideoPaging.isNearEnd(lineStart: 0, itemCount: 10, columns: 4))
        #expect(VideoPaging.isNearEnd(lineStart: 4, itemCount: 10, columns: 4))
        #expect(VideoPaging.isNearEnd(lineStart: 8, itemCount: 10, columns: 4))
    }

    @Test("a page that only fills the last line leaves that line near the end")
    func pageFillingLastLine() {
        // The line at 8 showed 2 videos; a page of 2 fills it to 4. It is still the last line,
        // so it asks again (no new line appears to do it).
        #expect(VideoPaging.isNearEnd(lineStart: 8, itemCount: 12, columns: 4))
        // A page that adds lines moves the end away from it.
        #expect(!VideoPaging.isNearEnd(lineStart: 8, itemCount: 24, columns: 4))
    }

    @Test("a list of one card a line asks for more from its last two cards")
    func compactList() {
        #expect(!VideoPaging.isNearEnd(lineStart: 7, itemCount: 10, columns: 1))
        #expect(VideoPaging.isNearEnd(lineStart: 8, itemCount: 10, columns: 1))
        #expect(VideoPaging.isNearEnd(lineStart: 9, itemCount: 10, columns: 1))
    }
}
