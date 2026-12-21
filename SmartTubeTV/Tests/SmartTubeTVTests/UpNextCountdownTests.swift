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

        private func endOfVideo(shuffle: Bool = false) async throws -> PlaybackViewModel {
            await CurrentQueueStore.shared.clear()
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            vm.settings.loopEnabled = false
            vm.settings.shuffleEnabled = shuffle
            vm.settings.autoplayEnabled = true
            vm.upNextCountdownSeconds = 8
            vm.currentVideo = current
            vm.relatedVideos = [recommended]
            vm.handlePlaybackEnd()
            // The countdown starts after one await on the queue store.
            for _ in 0..<10_000 where vm.upNext == nil { await Task.yield() }
            try #require(vm.upNext != nil)
            return vm
        }

        @Test("The end of the video shows the first related video as Up Next, without playing it yet")
        func endShowsUpNext() async throws {
            let vm = try await endOfVideo()

            #expect(vm.upNext == UpNextCountdown(video: recommended, secondsLeft: 8))
            #expect(vm.currentVideo?.id == current.id)
            vm.cancelUpNext()
        }

        @Test("With Shuffle on, the pick counts down too, so it can be cancelled")
        func shuffleCountsDown() async throws {
            let vm = try await endOfVideo(shuffle: true)

            #expect(vm.upNext == UpNextCountdown(video: recommended, secondsLeft: 8))
            #expect(vm.currentVideo?.id == current.id)
            vm.cancelUpNext()
        }

        @Test("Select on Up Next plays the video at once")
        func selectPlaysNow() async throws {
            let vm = try await endOfVideo()

            vm.playUpNextNow()
            await vm.playbackEndTask?.value
            await vm.session.loadTask?.value

            #expect(vm.upNext == nil)
            #expect(vm.currentVideo?.id == recommended.id)
        }

        @Test("Cancelling Up Next (the player stopping) plays nothing")
        func cancelPlaysNothing() async throws {
            let vm = try await endOfVideo()

            vm.cancelUpNext()
            await vm.playbackEndTask?.value

            #expect(vm.upNext == nil)
            #expect(vm.currentVideo?.id == current.id)
        }

        @Test("Another video picked during the countdown plays, and the recommendation doesn't follow it")
        func pickDuringCountdownWins() async throws {
            let vm = try await endOfVideo()
            let countdown = vm.playbackEndTask
            let picked = Video(id: "picked", title: "Picked", channelTitle: "Ch")

            vm.load(video: picked)
            await countdown?.value
            await vm.session.loadTask?.value

            #expect(vm.upNext == nil)
            #expect(vm.currentVideo?.id == picked.id)
        }

        @Test("Opening a page over the player during the countdown stops it")
        func suspendStopsCountdown() async throws {
            let vm = try await endOfVideo()

            vm.suspend()
            await vm.playbackEndTask?.value

            #expect(vm.upNext == nil)
            #expect(vm.currentVideo?.id == current.id)
        }

        @Test("The real end after a skipped outro doesn't start a second countdown")
        func secondEndKeepsOneCountdown() async throws {
            let vm = try await endOfVideo()
            let countdown = vm.playbackEndTask
            vm.upNext?.secondsLeft = 5

            vm.handlePlaybackEnd()

            #expect(vm.playbackEndTask == countdown)
            #expect(vm.upNext == UpNextCountdown(video: recommended, secondsLeft: 5))
            vm.cancelUpNext()
        }

        @Test("Skipping to the end pauses the video under the countdown")
        func skipToEndPauses() async throws {
            await CurrentQueueStore.shared.clear()
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            vm.settings.loopEnabled = false
            vm.settings.autoplayEnabled = false
            vm.currentVideo = current
            vm.isPlaying = true

            vm.skipToPlaybackEnd()
            await vm.playbackEndTask?.value

            #expect(!vm.isPlaying)
            #expect(vm.player.rate == 0)
            #expect(vm.videoEnded)
        }
    }
}
