import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// A quality switch over HLS replaces the player's item: a later error log must name that stream,
// not the one that played before.

@Suite("Quality switch stream URL")
@MainActor
struct QualitySwitchStreamURLTests {
    private let hlsURL = URL(string: "https://example.invalid/master.m3u8")

    private func playerOnAnotherStream() -> PlaybackViewModel {
        let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
        vm.playerInfo = PlayerInfo(
            video: PlaybackFixtures.video("v"), formats: [], hlsURL: hlsURL, dashURL: nil, captionTracks: [],
            trackingURLs: nil, endCards: [])
        vm.session.lastAttemptedStreamURL = URL(string: "https://example.invalid/previous.mp4")
        return vm
    }

    @Test("An HLS switch logs the HLS stream")
    func hlsSwitch() async {
        let vm = playerOnAnotherStream()
        await vm.reloadHLSItem(seekTo: 0, quality: .q720)
        #expect(vm.session.lastAttemptedStreamURL == hlsURL)
        vm.close()
    }

    @Test("So does the H.264-capped retry")
    func cappedRetry() async {
        let vm = playerOnAnotherStream()
        await vm.qualityManager.reloadHLSItemH264Capped(seekTo: 0)
        #expect(vm.session.lastAttemptedStreamURL == hlsURL)
        vm.close()
    }
}
