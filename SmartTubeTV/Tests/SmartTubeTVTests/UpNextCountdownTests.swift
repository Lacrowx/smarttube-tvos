import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

extension CurrentQueueStoreSharedSuites {
    @Suite("Up Next countdown before autoplay")
    @MainActor
    struct UpNextCountdownTests {
        private let current = Video(id: "current", title: "Current", channelTitle: "Ch")
        private let recommended = Video(id: "recommended", title: "Recommended", channelTitle: "Ch")

        private func endOfVideo() async -> PlaybackViewModel {
            await CurrentQueueStore.shared.clear()
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            vm.settings.loopEnabled = false
            vm.settings.shuffleEnabled = false
            vm.settings.autoplayEnabled = true
            vm.upNextCountdownSeconds = 8
            vm.currentVideo = current
            vm.relatedVideos = [recommended]
            vm.handlePlaybackEnd()
            while vm.upNext == nil { await Task.yield() }
            return vm
        }

        @Test("The end of the video shows the first related video as Up Next, without playing it yet")
        func endShowsUpNext() async {
            let vm = await endOfVideo()

            #expect(vm.upNext == UpNextCountdown(video: recommended, secondsLeft: 8))
            #expect(vm.currentVideo?.id == current.id)
            vm.cancelUpNext()
        }

        @Test("Select on Up Next plays the video at once")
        func selectPlaysNow() async {
            let vm = await endOfVideo()

            vm.playUpNextNow()
            await vm.playbackEndTask?.value
            await vm.session.loadTask?.value

            #expect(vm.upNext == nil)
            #expect(vm.currentVideo?.id == recommended.id)
        }

        @Test("Cancelling Up Next (the player stopping) plays nothing")
        func cancelPlaysNothing() async {
            let vm = await endOfVideo()

            vm.cancelUpNext()
            await vm.playbackEndTask?.value

            #expect(vm.upNext == nil)
            #expect(vm.currentVideo?.id == current.id)
        }
    }
}
