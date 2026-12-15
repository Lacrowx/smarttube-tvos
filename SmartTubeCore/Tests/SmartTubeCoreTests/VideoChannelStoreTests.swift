import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - VideoChannelStoreTests
//
// The TV home feed's cards get their channel from the tile's long-press panel.

@Suite("Video channel store")
@MainActor
struct VideoChannelStoreTests {

    private struct Failure: Error {}

    private let store = VideoChannelStore()
    private let api = MockInnerTubeAPI()
    private let homeVideo = Video(
        id: "v1", title: "t", channelTitle: "c", feedbackPanel: FeedbackPanelRef(panelId: "menu", params: "p1"))

    private var lookups: Int { api.calls.filter { $0.method == "fetchFeedbackPanelTokens" }.count }

    @Test("A home card's channel is looked up once")
    func looksUpOnce() async {
        api.feedbackPanelResult = FeedbackPanelTokens(channelId: "UC1")
        #expect(store.channelId(of: homeVideo) == nil)

        await store.loadChannelIfNeeded(of: homeVideo, api: api)
        await store.loadChannelIfNeeded(of: homeVideo, api: api)

        #expect(store.channelId(of: homeVideo) == "UC1")
        #expect(lookups == 1)
    }

    @Test("A channel the feed names needs no lookup, and without a panel there is none")
    func noLookup() async {
        let known = Video(
            id: "v2", title: "t", channelTitle: "c", channelId: "UC2",
            feedbackPanel: FeedbackPanelRef(panelId: "menu", params: "p2"))
        let unknown = Video(id: "v3", title: "t", channelTitle: "c")

        await store.loadChannelIfNeeded(of: known, api: api)
        await store.loadChannelIfNeeded(of: unknown, api: api)

        #expect(store.channelId(of: known) == "UC2")
        #expect(store.channelId(of: unknown) == nil)
        #expect(lookups == 0)
    }

    @Test("A failed lookup is tried again on the next focus")
    func retriesAfterFailure() async {
        api.errorToThrow = Failure()
        await store.loadChannelIfNeeded(of: homeVideo, api: api)
        #expect(store.channelId(of: homeVideo) == nil)

        api.errorToThrow = nil
        api.feedbackPanelResult = FeedbackPanelTokens(channelId: "UC1")
        await store.loadChannelIfNeeded(of: homeVideo, api: api)
        #expect(store.channelId(of: homeVideo) == "UC1")
    }

    @Test("A lookup goes on when the card that asked loses focus")
    func survivesCancellation() async {
        api.feedbackPanelResult = FeedbackPanelTokens(channelId: "UC1")
        var isAnswering = false
        api.feedbackPanelGate = { while !isAnswering { await Task.yield() } }

        let focus = Task { await store.loadChannelIfNeeded(of: homeVideo, api: api) }
        await waitForTasks { lookups == 1 }
        focus.cancel()
        isAnswering = true
        await focus.value

        #expect(store.channelId(of: homeVideo) == "UC1")
    }
}
