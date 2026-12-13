import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Watch Later from anywhere (cards and the player)

@Suite("Watch Later save and remove")
@MainActor
struct WatchLaterEditingTests {

    private func freshStore() throws -> WatchLaterMembershipStore {
        WatchLaterMembershipStore(defaults: try #require(UserDefaults(suiteName: "wl-edit-\(UUID().uuidString)")))
    }

    @Test("Save records the video with the entry token YouTube returned; remove uses it")
    func saveThenRemove() async throws {
        let store = try freshStore()
        let mock = MockInnerTubeAPI()
        mock.addToWatchLaterResult = "ENTRY_1"
        let video = Video(id: "vid_save_1", title: "T", channelTitle: "C")

        try await store.save(video, api: mock)
        #expect(store.contains(video.id))
        let token = try #require(store.entryToken(for: video, listedInWatchLater: false))
        #expect(token == "ENTRY_1")

        try await store.remove(video, entryToken: token, api: mock)
        #expect(!store.contains(video.id))
        #expect(mock.calls.last == MockInnerTubeAPI.Call(method: "removeFromWatchLater", args: ["ENTRY_1"]))
        #expect(store.entryToken(for: video, listedInWatchLater: false) == nil)
    }

    @Test("A failed save records nothing")
    func failedSave() async throws {
        let store = try freshStore()
        let mock = MockInnerTubeAPI()
        mock.watchLaterError = URLError(.notConnectedToInternet)
        let video = Video(id: "vid_save_2", title: "T", channelTitle: "C")
        await #expect(throws: URLError.self) { try await store.save(video, api: mock) }
        #expect(!store.contains(video.id))
    }

    @Test("Entry token: the Watch Later listing's own, unless removed since; never another playlist's")
    func entryTokens() throws {
        let store = try freshStore()
        let listed = Video(id: "vid_wl_1", title: "T", channelTitle: "C", playlistId: "WL", setVideoId: "WL_ENTRY")
        #expect(store.entryToken(for: listed, listedInWatchLater: true) == "WL_ENTRY")
        #expect(store.entryToken(for: listed, listedInWatchLater: false) == nil)

        store.markRemoved(listed.id, entryToken: "WL_ENTRY")
        #expect(store.entryToken(for: listed, listedInWatchLater: true) == nil)

        // Saved again without a token: the stale listing's spent token must not come back.
        store.markSaved(listed, setVideoId: nil)
        #expect(store.entryToken(for: listed, listedInWatchLater: true) == nil)

        // A fresh listing of the video saved again (here or on another device) has a new token.
        var relisted = listed
        relisted.setVideoId = "WL_ENTRY_2"
        store.markRemoved(listed.id)
        #expect(store.entryToken(for: relisted, listedInWatchLater: true) == "WL_ENTRY_2")

        // Saved from another playlist: that playlist's entry token must not be used for Watch Later.
        let fromPlaylist = Video(
            id: "vid_pl_1", title: "T", channelTitle: "C", playlistId: "PLx", setVideoId: "PL_ENTRY")
        store.markSaved(fromPlaylist, setVideoId: nil)
        #expect(store.entryToken(for: fromPlaylist, listedInWatchLater: false) == nil)
    }
}
