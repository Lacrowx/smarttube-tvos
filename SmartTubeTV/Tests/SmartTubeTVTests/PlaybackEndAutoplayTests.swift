import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - PlaybackEndAutoplayTests
//
// Regression: with the queue exhausted at the end of playback, handlePlaybackEnd() falls through to
// relatedVideos instead of just setting videoEnded.

extension CurrentQueueStoreSharedSuites {
    @Suite("Playback end — queue exhaustion autoplay (#243)")
    @MainActor
    struct PlaybackEndAutoplayTests {

        @Test("Queue exhausted + autoplay enabled → falls through to first related video")
        func queueExhaustionFallsThroughToRecommendations() async throws {
            await CurrentQueueStore.shared.clear()
            defer { Task { await CurrentQueueStore.shared.clear() } }

            let queuedVideo = Video(id: "queued-1", title: "Queued Video", channelTitle: "Ch")
            await CurrentQueueStore.shared.replaceAll(with: [queuedVideo])

            // Loading the recommendation asks the fake, never the network.
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            vm.settings.queueShuffleEnabled = false
            vm.settings.whenVideoEnds = .playNext

            // currentVideo is the single queue item at index 0, tagged with playlistId/playlistIndex
            vm.currentVideo = await CurrentQueueStore.shared.videoAt(index: 0)

            let recommended = Video(id: "recommended-1", title: "Recommended Video", channelTitle: "Ch")
            vm.relatedVideos = [recommended]

            vm.handlePlaybackEnd()

            // handlePlaybackEnd() picks what plays next in a task that awaits CurrentQueueStore.
            await vm.playbackEndTask?.value
            await vm.session.loadTask?.value

            #expect(
                vm.currentVideo?.id == recommended.id,
                "Expected autoplay to fall through to the first related video after the queue was exhausted")
            #expect(vm.videoEnded == false, "videoEnded must not be set when a recommendation was loaded")
        }

        @Test("The video autoplay picks loads to its answer, although its load ends the task that picked it")
        func autoplayedVideoLoads() async {
            let api = FakePlaybackAPI()
            let recommended = PlaybackFixtures.video("recommended")
            await api.answer(
                .iOS, for: recommended.id,
                with: .success(PlaybackFixtures.streamlessInfo(recommended.id, from: "recommended")))
            let vm = PlaybackFixtures.player(api: api)
            vm.settings.whenVideoEnds = .playNext
            vm.currentVideo = PlaybackFixtures.video("ended")
            vm.relatedVideos = [recommended]

            vm.handlePlaybackEnd()
            await vm.playbackEndTask?.value
            await vm.session.loadTask?.value

            #expect(vm.playerInfo?.video.title == "recommended")
            #expect(vm.error != nil, "an answer without a stream ends the load")
        }

        @Test("Stop ends with the video, although there are related videos")
        func stopPlaysNothing() async {
            await CurrentQueueStore.shared.clear()
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            vm.settings.whenVideoEnds = .stop
            vm.currentVideo = PlaybackFixtures.video("ended")
            vm.relatedVideos = [PlaybackFixtures.video("recommended")]

            vm.handlePlaybackEnd()
            await vm.playbackEndTask?.value

            #expect(vm.currentVideo?.id == "ended")
            #expect(vm.videoEnded)
        }

        @Test("Repeat starts the video again: nothing else plays, and it hasn't ended")
        func repeatStaysOnTheVideo() async {
            await CurrentQueueStore.shared.clear()
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            vm.settings.whenVideoEnds = .loop
            vm.currentVideo = PlaybackFixtures.video("ended")
            vm.relatedVideos = [PlaybackFixtures.video("recommended")]

            vm.handlePlaybackEnd()

            #expect(vm.playbackEndTask == nil)
            #expect(vm.currentVideo?.id == "ended")
            #expect(!vm.videoEnded)
            vm.stop()
        }

        @Test("Queue exhausted + autoplay disabled + no related videos → videoEnded becomes true")
        func queueExhaustionWithNoFallbackEndsVideo() async throws {
            await CurrentQueueStore.shared.clear()
            defer { Task { await CurrentQueueStore.shared.clear() } }

            let queuedVideo = Video(id: "queued-2", title: "Queued Video", channelTitle: "Ch")
            await CurrentQueueStore.shared.replaceAll(with: [queuedVideo])

            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            vm.settings.queueShuffleEnabled = false
            vm.settings.whenVideoEnds = .stop

            vm.currentVideo = await CurrentQueueStore.shared.videoAt(index: 0)
            vm.relatedVideos = []

            vm.handlePlaybackEnd()

            await vm.playbackEndTask?.value

            #expect(
                vm.videoEnded,
                "videoEnded should become true when the queue is exhausted and there is nothing to autoplay")
        }
    }
}
