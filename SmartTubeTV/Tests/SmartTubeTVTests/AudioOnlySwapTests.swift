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

        /// A tenth of a second of silence: a file AVFoundation opens without a network.
        private func silentAudioFile() throws -> URL {
            let sampleRate: UInt32 = 8_000
            let samples = Data(count: Int(sampleRate) / 10 * 2)
            var header = Data("RIFF".utf8)
            func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { header += $0 } }
            append(UInt32(36 + samples.count))
            header += Data("WAVEfmt ".utf8)
            append(UInt32(16))
            append(UInt16(1))  // PCM
            append(UInt16(1))  // mono
            append(sampleRate)
            append(sampleRate * 2)
            append(UInt16(2))
            append(UInt16(16))
            header += Data("data".utf8)
            append(UInt32(samples.count))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("silence-\(UUID()).wav")
            try (header + samples).write(to: url)
            return url
        }

        /// A player on `first` with audio-only on, whose swap to audio waits for AndroidVR's
        /// answer (its only audio file) until the test releases it.
        private func playerSwappingToAudio(api: FakePlaybackAPI) async throws -> (PlaybackViewModel, Task<Void, Never>)
        {
            let audio = VideoFormat(
                label: "audio", width: 0, height: 0, fps: 0, mimeType: "audio/mp4; codecs=\"mp4a.40.2\"",
                url: try silentAudioFile())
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
            let swap = vm.loadBoundTask { await vm.loadAudioOnlyItemIfEnabled(liveToggle: true) }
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
    }
}
