import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// Opening a video's audio file can take minutes: a swap to audio that finishes after another
// video started, or after audio-only was turned off, must change nothing. load() writes the
// shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("Audio-only swap tied to its video")
    @MainActor
    struct AudioOnlySwapTests {
        private let first = PlaybackFixtures.video("first")

        /// A player on `first` with audio-only on, whose swap to audio waits for AndroidVR's
        /// answer (its only audio file) until the test releases it.
        private func playerSwappingToAudio(api: FakePlaybackAPI) async throws -> (PlaybackViewModel, Task<Void, Never>)
        {
            let audio = VideoFormat(
                label: "audio", width: 0, height: 0, fps: 0, mimeType: "audio/mp4; codecs=\"mp4a.40.2\"",
                url: try PlaybackFixtures.localAudioFile(seconds: 1))
            await api.answer(
                .androidVR, for: first.id,
                with: .success(
                    PlayerInfo(
                        video: first, formats: [audio], hlsURL: nil, dashURL: nil, captionTracks: [],
                        trackingURLs: nil, endCards: [])))
            await api.hold("AndroidVR \(first.id)")
            let vm = PlaybackFixtures.player(api: api)
            vm.currentVideo = first
            vm.playerInfo = PlaybackFixtures.streamlessInfo(first.id, from: "iOS")
            vm.route = PlaybackRoute(.regular(hls: true))
            vm.isAudioOnlyMode = true
            let swap = vm.session.run(.audioOnly) { await vm.loadAudioOnlyItemIfEnabled(liveToggle: true) }
            await api.requestArrived("AndroidVR \(first.id)")
            return (vm, swap)
        }

        @Test("An audio file that opens after the next video started doesn't replace it")
        func swapAfterNextLoadChangesNothing() async throws {
            let api = FakePlaybackAPI()
            let (vm, swap) = try await playerSwappingToAudio(api: api)

            vm.load(video: PlaybackFixtures.video("second"))
            await vm.session.loadTask?.value
            await api.release("AndroidVR \(first.id)")
            await swap.value

            #expect(vm.currentVideo?.id == "second")
            #expect(vm.player.currentItem == nil)
            #expect(vm.route?.audioOnly != true)
            #expect(vm.isAudioOnlyMode)
        }

        @Test("An audio file that opens after audio-only was turned off doesn't replace the video")
        func swapAfterTurningOffChangesNothing() async throws {
            let api = FakePlaybackAPI()
            let (vm, swap) = try await playerSwappingToAudio(api: api)

            vm.toggleAudioOnlyLive()
            await api.release("AndroidVR \(first.id)")
            await swap.value

            #expect(!vm.isAudioOnlyMode)
            #expect(vm.player.currentItem == nil)
            #expect(vm.route?.audioOnly == false)
        }

        @Test("An audio file that opens under a page over the player starts nothing; the way back loads again")
        func swapUnderAPageStartsNothing() async throws {
            let api = FakePlaybackAPI()
            let (vm, swap) = try await playerSwappingToAudio(api: api)

            vm.suspend()
            await api.release("AndroidVR \(first.id)")
            await swap.value

            #expect(vm.player.currentItem == nil)
            #expect(vm.restartLoadStoppedBySuspend())
            vm.close()
        }

        @Test("Turning audio-only off right before another video starts doesn't bring the last one back")
        func turningOffBeforeNextLoadChangesNothing() async throws {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            vm.currentVideo = first
            vm.route = PlaybackRoute(.webM(hdr: false, tvSignIn: .networkBlock))
            vm.route?.audioOnly = true
            vm.session.videoItemBeforeAudioOnly = AVPlayerItem(url: try PlaybackFixtures.localAudioFile(seconds: 1))
            vm.isAudioOnlyMode = true

            vm.toggleAudioOnlyLive()
            vm.load(video: PlaybackFixtures.video("second"))
            await vm.session.loadTask?.value

            #expect(vm.currentVideo?.id == "second")
            #expect(vm.player.currentItem == nil)
        }

        @Test("Turning audio-only off goes back to the video's own stream, on a route without HLS")
        func turningOffRestoresVideoItem() async throws {
            let api = FakePlaybackAPI()
            let (vm, swap) = try await playerSwappingToAudio(api: api)
            vm.route = PlaybackRoute(.webM(hdr: false, tvSignIn: .networkBlock))
            let videoItem = AVPlayerItem(url: try PlaybackFixtures.localAudioFile(seconds: 1))
            vm.player.replaceCurrentItem(with: videoItem)
            await api.release("AndroidVR \(first.id)")
            await swap.value
            try #require(vm.route?.audioOnly == true && vm.player.currentItem !== videoItem)

            vm.toggleAudioOnlyLive()
            for _ in 0..<10_000 where vm.player.currentItem !== videoItem { await Task.yield() }

            #expect(vm.player.currentItem === videoItem)
            #expect(vm.route?.stream == .webM(hdr: false, tvSignIn: .networkBlock))
        }

        @Test("The stream named in the logs is the audio file's while it plays, then the video's again")
        func loggedStreamFollowsTheSwap() async throws {
            let api = FakePlaybackAPI()
            let (vm, swap) = try await playerSwappingToAudio(api: api)
            let videoURL = try #require(URL(string: "https://example.com/video.mp4"))
            vm.session.lastAttemptedStreamURL = videoURL
            vm.player.replaceCurrentItem(with: AVPlayerItem(url: try PlaybackFixtures.localAudioFile(seconds: 1)))
            await api.release("AndroidVR \(first.id)")
            await swap.value
            #expect(vm.session.playingStreamURL?.lastPathComponent == "audio.m4a")

            vm.toggleAudioOnlyLive()
            #expect(vm.session.playingStreamURL == videoURL)
        }

        /// A player whose regular item was replaced by the audio file before it was ready.
        private func playerStillLoading(videoItem: AVPlayerItem?, api: FakePlaybackAPI) -> PlaybackViewModel {
            let vm = PlaybackFixtures.player(api: api)
            vm.currentVideo = first
            vm.playerInfo = PlaybackFixtures.streamlessInfo(first.id, from: "iOS")
            vm.route = PlaybackRoute(.regular(hls: true))
            vm.route?.audioOnly = true
            vm.isAudioOnlyMode = true
            vm.isLoading = true
            vm.session.videoItemBeforeAudioOnly = videoItem
            return vm
        }

        @Test(
            "An audio file that fails before the video was ready: the video ends the load, at its position",
            .timeLimit(.minutes(1)))
        func failedAudioEndsTheLoad() async throws {
            let videoItem = AVPlayerItem(url: try PlaybackFixtures.localAudioFile(seconds: 20))
            videoItem.preferredMaximumResolution = CGSize(width: 640, height: 360)
            let vm = playerStillLoading(videoItem: videoItem, api: FakePlaybackAPI())

            vm.audioOnlyItemFailed(startedAt: 12, liveToggle: false)
            try #require(vm.player.currentItem === videoItem)
            await waitUntil { !vm.isLoading && vm.currentTime >= 12 }

            #expect(!vm.isAudioOnlyMode)
            vm.close()
        }

        @Test("An audio file that fails when the video's stream failed too reloads the video")
        func failedAudioWithoutVideoItemReloads() async {
            let api = FakePlaybackAPI()
            let vm = playerStillLoading(videoItem: nil, api: api)

            vm.audioOnlyItemFailed(startedAt: 12, liveToggle: false)
            await vm.session.exhaustiveRetryTask?.value

            #expect(await !api.requests.isEmpty)
            #expect(vm.error != nil)
            #expect(!vm.isLoading)
        }
    }
}
