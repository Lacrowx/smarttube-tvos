import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// load() writes the shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("Player load resets the last video's state")
    @MainActor
    struct PlaybackLoadResetTests {
        @Test("A new load starts a new session: the last one's tasks end and its state goes")
        func loadReplacesTheSession() async {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            let last = vm.session
            let (gate, opener) = AsyncStream.makeStream(of: Void.self)
            defer { opener.finish() }
            let retry = Task<Void, Never> { for await _ in gate {} }
            last.exhaustiveRetryTask = retry
            last.route = PlaybackRoute(.av1(blocked: true))

            vm.load(video: PlaybackFixtures.video("next"))

            #expect(vm.session !== last)
            #expect(vm.session.generation == last.generation + 1)
            #expect(retry.isCancelled)
            #expect(vm.route == nil)
            #expect(vm.blockedNetworkRoute == nil)
            await vm.session.loadTask?.value
        }

        @Test("A new load drops the last video's player answer, related videos and Next")
        func loadClearsRelatedVideos() async {
            let api = FakePlaybackAPI()
            let vm = PlaybackFixtures.player(api: api)
            vm.playerInfo = PlaybackFixtures.streamlessInfo("last", from: "iOS")
            vm.relatedVideos = [PlaybackFixtures.video("related")]
            vm.hasNext = true

            vm.load(video: PlaybackFixtures.video("next"))

            // Stats for Nerds names playerInfo's video before currentVideo's (#225).
            #expect(vm.playerInfo == nil)
            #expect(vm.relatedVideos.isEmpty)
            #expect(!vm.hasNext)
            await vm.session.loadTask?.value
            // The load failed (no client answers): still no list from the last video.
            #expect(vm.relatedVideos.isEmpty)
            #expect(!vm.isLoading)
        }

        @Test("A new load drops the last video's skip button")
        func loadClearsSkipButton() async {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            let segment = SponsorSegment(id: UUID(), start: 10, end: 20, category: .intro)
            vm.sponsorSegments = [segment]
            vm.currentToastSegment = segment

            vm.load(video: PlaybackFixtures.video("next"))

            #expect(vm.sponsorSegments.isEmpty)
            #expect(vm.currentToastSegment == nil)
            await vm.session.loadTask?.value
        }

        @Test("Related videos from a search that ends after the next load started are dropped")
        func staleSearchResultsAreDropped() async {
            let api = FakePlaybackAPI()
            let first = PlaybackFixtures.video("first")
            await api.answerSearch(with: [PlaybackFixtures.video("found")])
            await api.hold("search \(first.title)")
            let vm = PlaybackFixtures.player(api: api)
            vm.currentVideo = first
            vm.session.phase2Task = Task {
                await vm.loadAsyncPhase2(
                    video: first, cached: await FakePreloadCache().consume(videoId: first.id),
                    info: PlaybackFixtures.streamlessInfo(first.id, from: "iOS"), tracking: nil,
                    sponsorCached: true)
            }
            let phase2 = vm.session.phase2Task
            await api.requestArrived("search \(first.title)")

            vm.load(video: PlaybackFixtures.video("second"))
            await api.release("search \(first.title)")
            await phase2?.value
            await vm.session.loadTask?.value

            #expect(vm.currentVideo?.id == "second")
            #expect(vm.relatedVideos.isEmpty)
            #expect(!vm.hasNext)
        }
    }
}
