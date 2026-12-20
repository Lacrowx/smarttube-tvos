import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// A reload of YouTube's HLS stream in place of a stream issued to this network's IPv4 address.
extension CurrentQueueStoreSharedSuites {
    @Suite("HLS reloads over IPv4", .timeLimit(.minutes(1)))
    @MainActor
    struct IPv4ReloadTests {
        private let videoId = "ipv4-reload"

        @Test("The HLS stream that takes over from AV1 loads over IPv4 as well")
        func afterAV1() async throws {
            let player = ScriptedPlayer(items: [.ready, .ready], decoding: [.av1], passing: [])
            player.stopTimeUpdates()
            try await PlayerRoute.av1.prepare(player, videoId: videoId)
            // Its answer has YouTube's HLS stream as well.
            await player.api.answer(
                .visionOS, for: videoId,
                with: ScriptedMedia.answer(
                    videoId,
                    formats: [
                        ScriptedMedia.video(
                            2160, codec: "video/mp4; codecs=\"av01.0.12M.08\"",
                            url: try ScriptedMedia.remote("av1-2160.mp4")),
                        ScriptedMedia.audio(url: try ScriptedMedia.remote("audio.m4a")),
                    ], hls: try ScriptedMedia.remote("visionos.m3u8")))
            await player.api.onlyOverIPv4 { _ in true }
            let vm = player.vm
            vm.load(video: PlaybackFixtures.video(videoId))
            await vm.session.loadTask?.value
            try #require(vm.route?.isAV1 == true)
            try #require(vm.session.stream?.loadsOverIPv4 == true)

            vm.reloadHLS(of: vm.session, in: .auto, upTo: nil, seekTo: 0)
            await vm.session.work[.qualitySwitch]?.value

            #expect(vm.session.stream?.hls != nil)
            #expect(vm.session.stream?.ipv4Server != nil)
            vm.close()
        }
    }
}
