import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - PlayNextOutsideQueueTests
//
// "Play Next" on a card while the player isn't playing from the queue (a video started
// from Home, say) must still make that video the next one: for Next Video and when the
// current video ends, ahead of the related videos.

extension CurrentQueueStoreSharedSuites {
    @Suite("Play Next outside the queue")
    @MainActor
    struct PlayNextOutsideQueueTests {

        private func makeViewModel(autoplay: Bool) -> PlaybackViewModel {
            let vm = PlaybackViewModel()
            vm.settings.loopEnabled = false
            vm.settings.queueShuffleEnabled = false
            vm.settings.shuffleEnabled = false
            vm.settings.autoplayEnabled = autoplay
            vm.currentVideo = Video(id: "home-video", title: "From Home", channelTitle: "Ch")
            vm.relatedVideos = [Video(id: "related-1", title: "Related", channelTitle: "Ch")]
            return vm
        }

        @Test("Next Video plays the Play Next pick instead of the first related video")
        func nextVideoPlaysPick() async {
            await CurrentQueueStore.shared.clear()
            defer { Task { await CurrentQueueStore.shared.clear() } }
            await CurrentQueueStore.shared.insertAfterPlaying(
                Video(id: "picked", title: "Picked", channelTitle: "Ch"))

            let vm = makeViewModel(autoplay: true)
            await vm.advanceToNext()

            #expect(vm.currentVideo?.id == "picked")
        }

        @Test("The end of the video plays the Play Next pick, even with autoplay off")
        func endPlaysPick() async {
            await CurrentQueueStore.shared.clear()
            defer { Task { await CurrentQueueStore.shared.clear() } }
            await CurrentQueueStore.shared.insertAfterPlaying(
                Video(id: "picked", title: "Picked", channelTitle: "Ch"))

            let vm = makeViewModel(autoplay: false)
            await vm.advanceAfterPlaybackEnd()

            #expect(vm.currentVideo?.id == "picked")
            #expect(vm.videoEnded == false)
        }

        @Test("The end of a short leaves the Play Next pick for the regular player")
        func shortEndKeepsPick() async {
            await CurrentQueueStore.shared.clear()
            defer { Task { await CurrentQueueStore.shared.clear() } }
            await CurrentQueueStore.shared.insertAfterPlaying(
                Video(id: "picked", title: "Picked", channelTitle: "Ch"))

            let vm = makeViewModel(autoplay: false)
            let short = vm.currentVideo?.id
            vm.playsPlayNextPickAtEnd = false
            await vm.advanceAfterPlaybackEnd()

            #expect(vm.currentVideo?.id == short)
            #expect(vm.videoEnded)
            #expect(await CurrentQueueStore.shared.takeUpNext(excluding: nil)?.id == "picked")
        }

        @Test("Without a Play Next pick, Next Video still plays the first related video")
        func nextVideoWithoutPickPlaysRelated() async {
            await CurrentQueueStore.shared.clear()
            defer { Task { await CurrentQueueStore.shared.clear() } }

            let vm = makeViewModel(autoplay: true)
            await vm.advanceToNext()

            #expect(vm.currentVideo?.id == "related-1")
        }
    }
}
