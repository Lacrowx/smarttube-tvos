import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - WatchLaterMembershipStoreTests (#39)

@Suite("Watch Later membership store (#39)", .serialized)
@MainActor
struct WatchLaterMembershipStoreTests {

    /// Each test gets its own store and defaults suite. The shared singleton loads whatever
    /// earlier runs persisted, and other suites can create it first, so tests on it were
    /// order-dependent.
    private func freshStore() -> (WatchLaterMembershipStore, UserDefaults) {
        let defaults = scratchDefaults("wl")
        return (WatchLaterMembershipStore(defaults: defaults), defaults)
    }

    @Test("markSaved adds the id; contains reflects it")
    func markSavedAddsId() {
        let (store, _) = freshStore()
        store.markSaved("VID_SAVE_TEST")
        #expect(store.contains("VID_SAVE_TEST"))
    }

    @Test("markRemoved removes a previously saved id")
    func markRemovedRemovesId() {
        let (store, _) = freshStore()
        store.markSaved("VID_REMOVE_TEST")
        #expect(store.contains("VID_REMOVE_TEST"))
        store.markRemoved("VID_REMOVE_TEST")
        #expect(!store.contains("VID_REMOVE_TEST"))
    }

    @Test("reset forgets the saved videos, also on disk")
    func resetForgetsEverything() {
        let (store, defaults) = freshStore()
        store.markSaved(Video(id: "VID_RESET_TEST", title: "", channelTitle: ""), setVideoId: "entry")
        store.reset()
        #expect(!store.contains("VID_RESET_TEST"))
        #expect(store.setVideoId(for: "VID_RESET_TEST") == nil)
        #expect(WatchLaterMembershipStore(defaults: defaults).videoIds.isEmpty)
    }

    @Test("markSaved writes the id to the exact UserDefaults key the store reads on init")
    func markSavedWritesToPersistenceKey() {
        let (store, defaults) = freshStore()
        store.markSaved("VID_PERSIST_TEST")
        let raw = defaults.stringArray(forKey: "com.smarttube.watchLaterMembership") ?? []
        #expect(
            raw.contains("VID_PERSIST_TEST"),
            "markSaved must persist to the same UserDefaults key the store's init reads from, or a fresh launch loses saved state"
        )
        #expect(WatchLaterMembershipStore(defaults: defaults).contains("VID_PERSIST_TEST"))
    }

    @Test("markSaved(video:) keeps the video's token; markRemoved forgets it (#157)")
    func savedVideoKeepsToken() {
        let (store, _) = freshStore()
        store.markSaved(Video(id: "VID_A", title: "A", channelTitle: "C"), setVideoId: "TOKEN_A")
        #expect(store.setVideoId(for: "VID_A") == "TOKEN_A")
        #expect(store.contains("VID_A"))
        store.markRemoved("VID_A")
        #expect(store.setVideoId(for: "VID_A") == nil)
    }

    @Test("A video moves out of a playlist only with its entry token, and never out of the queue")
    func moveNeedsEntryToken() {
        let (store, _) = freshStore()
        var video = Video(id: "VID_A", title: "A", channelTitle: "C")
        #expect(store.entryToken(movingOutOf: "PL1", video) == nil)

        video.setVideoId = "TOKEN_A"
        #expect(store.entryToken(movingOutOf: "PL1", video) == "TOKEN_A")
        #expect(store.entryToken(movingOutOf: "WL", video) == "TOKEN_A")
        #expect(store.entryToken(movingOutOf: CurrentQueueStore.playlistID, video) == nil)
        #expect(store.entryToken(movingOutOf: nil, video) == nil)
    }
}
