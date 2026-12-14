import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - StoredListDecodingTests
//
// The stores read what earlier releases saved, and an entry they can't read costs only that
// entry: a failed decode used to leave the store empty, and its next save wiped the data.

@Suite("Stored lists decode entry by entry")
struct StoredListDecodingTests {

    /// A video as this release saves it (`Video.slimmedForStorage`, `JSONEncoder` defaults).
    private static let savedVideo = """
        {"id":"vid1","title":"Title","channelTitle":"Channel","channelId":"UC1",\
        "thumbnailURL":"https:\\/\\/i.ytimg.com\\/vi\\/vid1\\/hqdefault.jpg","duration":61,\
        "isLive":false,"isUpcoming":false,"isShort":true,"hasPortraitThumbnail":false,"badges":[]}
        """

    @Test("A video saved by this release still reads the same")
    func savedVideoStillDecodes() throws {
        let video = try JSONDecoder().decode(Video.self, from: Data(Self.savedVideo.utf8))
        #expect(video.id == "vid1")
        #expect(video.title == "Title")
        #expect(video.channelId == "UC1")
        #expect(video.duration == 61)
        #expect(video.isShort)
        let original = Video(id: "v", title: "t", channelTitle: "c", isLive: true, badges: ["4K"])
        #expect(try JSONDecoder().decode(Video.self, from: JSONEncoder().encode(original)) == original)
    }

    @Test("A video saved without the flags gets their defaults")
    func videoWithoutFlags() throws {
        let video = try JSONDecoder().decode(Video.self, from: Data(#"{"id":"vid1","title":"T"}"#.utf8))
        #expect(video.channelTitle.isEmpty)
        #expect(!video.isLive && !video.isUpcoming && !video.isShort && !video.hasPortraitThumbnail)
        #expect(video.badges.isEmpty)
    }

    @Test("A followed channel saved by this release still reads the same, and one without a date too")
    func savedChannelStillDecodes() throws {
        let saved =
            #"{"id":"UC1","title":"Channel","thumbnailURL":"https:\/\/yt3.ggpht.com\/a.jpg","addedAt":700000000}"#
        let channel = try JSONDecoder().decode(LocalChannel.self, from: Data(saved.utf8))
        #expect(channel.title == "Channel")
        #expect(channel.addedAt == Date(timeIntervalSinceReferenceDate: 700_000_000))
        let undated = try JSONDecoder().decode(LocalChannel.self, from: Data(#"{"id":"UC2","title":"T"}"#.utf8))
        #expect(undated.addedAt == .distantPast)
    }

    @Test("The queue keeps the entries it can read")
    func queueSkipsBadEntry() async {
        let suite = scratchSuiteName("queue-decode")
        let stored = "[\(Self.savedVideo),{\"title\":\"no id\"},{\"id\":\"vid2\"}]"
        UserDefaults(suiteName: suite)?.set(Data(stored.utf8), forKey: CurrentQueueStore.defaultsKey)
        let store = CurrentQueueStore(suiteName: suite)
        #expect(await store.videos.map(\.id) == ["vid1", "vid2"])
    }

    @Test("The followed channels keep the entries they can read")
    func followedChannelsSkipBadEntry() async {
        let suite = scratchSuiteName("channels-decode")
        let stored = #"{"UC1":{"id":"UC1","title":"A","addedAt":1},"UC2":{"title":"no id"}}"#
        UserDefaults(suiteName: suite)?.set(Data(stored.utf8), forKey: LocalSubscriptionStore.defaultsKey)
        let store = LocalSubscriptionStore(suiteName: suite)
        #expect(await store.allChannels().map(\.id) == ["UC1"])
    }

    @MainActor
    @Test("The watch history keeps the entries it can read")
    func historySkipsBadEntry() {
        let defaults = scratchDefaults("history-decode")
        let stored = "[{\"video\":\(Self.savedVideo),\"watchedAt\":1},{\"video\":{},\"watchedAt\":2}]"
        defaults.set(Data(stored.utf8), forKey: "com.smarttube.localWatchHistory")
        #expect(LocalWatchHistoryStore(defaults: defaults).videos.map(\.id) == ["vid1"])
    }
}
