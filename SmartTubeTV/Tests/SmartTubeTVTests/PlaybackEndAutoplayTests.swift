import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - PlaybackEndAutoplayTests
//
// Regression tests for task #243: when the user's queue (CurrentQueueStore) is
// exhausted at the end of playback, handlePlaybackEnd() must fall through to
// YouTube's recommended videos (relatedVideos) the same way it already does
// when there's no queue at all — instead of unconditionally setting
// videoEnded = true.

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
            vm.settings.loopEnabled = false
            vm.settings.queueShuffleEnabled = false
            vm.settings.shuffleEnabled = false
            vm.settings.autoplayEnabled = true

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

        @Test("Queue exhausted + autoplay disabled + no related videos → videoEnded becomes true")
        func queueExhaustionWithNoFallbackEndsVideo() async throws {
            await CurrentQueueStore.shared.clear()
            defer { Task { await CurrentQueueStore.shared.clear() } }

            let queuedVideo = Video(id: "queued-2", title: "Queued Video", channelTitle: "Ch")
            await CurrentQueueStore.shared.replaceAll(with: [queuedVideo])

            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            vm.settings.loopEnabled = false
            vm.settings.queueShuffleEnabled = false
            vm.settings.shuffleEnabled = false
            vm.settings.autoplayEnabled = false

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
