import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// What the viewer does while only the sound plays counts for the video it goes back to.
extension CurrentQueueStoreSharedSuites {
    @Suite("Changes while audio-only plays", .timeLimit(.minutes(1)))
    @MainActor
    struct AudioOnlyChangesTests {
        private let videoId = "audio-only"

        /// A player whose HLS video plays as audio only; `then` is what becomes of the later items.
        private func playingAudio(
            then: [ScriptedItemStatuses.Outcome] = []
        ) async throws -> (ScriptedPlayer, audio: AVPlayerItem) {
            let player = ScriptedPlayer(items: [.ready, .ready] + then, passing: [])
            player.stopTimeUpdates()
            try await PlayerRoute.audioOnly.prepare(player, videoId: videoId)
            player.vm.load(video: PlaybackFixtures.video(videoId))
            let audio = try await player.statuses.item(2)
            await waitUntil { !player.vm.isLoading }
            try #require(player.vm.route?.audioOnly == true)
            return (player, audio)
        }

        @Test("A picked quality leaves the sound alone and is there when the video comes back")
        func qualityPick() async throws {
            let (player, audio) = try await playingAudio()
            let vm = player.vm
            let video = try #require(vm.session.videoItemBeforeAudioOnly)

            vm.selectFormat(ScriptedMedia.h264(720, url: try ScriptedMedia.remote("720.mp4")))
            #expect(vm.player.currentItem === audio)
            #expect(!vm.isQualityChangePending)

            vm.toggleAudioOnlyLive()
            #expect(vm.player.currentItem === video)
            #expect(video.preferredMaximumResolution.height == 720)
            vm.close()
        }

        @Test("Turned on while the video is paused, the sound waits for Play too", arguments: [true, false])
        func pausedVideo(playing: Bool) async throws {
            let player = ScriptedPlayer(items: [.ready, .neverReady], passing: [])
            let vm = player.vm
            player.stopTimeUpdates()
            try await PlayerRoute.audioOnly.prepare(player, videoId: videoId)
            vm.isAudioOnlyMode = false
            vm.load(video: PlaybackFixtures.video(videoId))
            await waitUntil { !vm.isLoading && vm.isPlaying }
            if !playing {
                vm.player.pause()
                vm.isPlaying = false
            }

            vm.toggleAudioOnlyLive()
            let audio = try await player.statuses.item(2)
            vm.isLoading = true
            player.statuses.report(.readyToPlay, for: audio)
            await waitUntil { !vm.isLoading }

            #expect(vm.isPlaying == playing)
            #expect((vm.player.rate != 0) == playing)
            vm.close()
        }

        @Test("The sound of a partly watched video starts where it was left, on every other route too")
        func savedPosition() async throws {
            let videoId = "audio-only-\(UUID().uuidString)"
            await VideoStateStore.shared.save(videoId: videoId, position: 10, duration: 20)
            let player = ScriptedPlayer(items: [.ready, .ready], passing: [])
            try await PlayerRoute.composition.prepare(player, videoId: videoId)
            player.vm.isAudioOnlyMode = true

            player.vm.load(video: PlaybackFixtures.video(videoId))
            _ = try await player.statuses.item(2)
            await waitUntil { player.vm.currentTime > 0 }

            #expect(player.vm.currentTime >= 10)
            player.vm.close()
            await VideoStateStore.shared.clear(videoId: videoId)
        }

        @Test("Without its item and an HLS stream, the video is loaded again where the sound was")
        func videoWithoutHLS() async throws {
            let (player, _) = try await playingAudio(then: [.neverReady])
            let vm = player.vm
            await player.api.answer(
                .iOS, for: videoId,
                with: ScriptedMedia.answer(videoId, hls: try ScriptedMedia.copy("video.mp4")))
            vm.playerInfo = PlaybackFixtures.streamlessInfo(videoId, from: "iOS")
            vm.session.videoItemBeforeAudioOnly = nil
            vm.currentTime = 7

            vm.toggleAudioOnlyLive()
            let reloaded = try await player.statuses.item(3)

            #expect(vm.player.currentItem === reloaded)
            #expect(vm.session.savedPositionToRestore == 7)
            vm.close()
        }
    }
}
