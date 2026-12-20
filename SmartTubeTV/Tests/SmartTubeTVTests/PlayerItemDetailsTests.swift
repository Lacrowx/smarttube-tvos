import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Player item details")
@MainActor
struct PlayerItemDetailsTests {
    private func readyItem() -> AVPlayerItem { AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")) }

    @Test("A quality change that began paused stays paused when the new item is ready")
    func pausedQualityChangeStaysPaused() {
        let vm = PlaybackViewModel()
        vm.player.rate = 0
        vm.isQualityChangePending = true

        vm.qualityItemDidBecomeReady(readyItem(), seekTo: 0)

        #expect(!vm.isPlaying)
        #expect(vm.player.rate == 0)
    }

    @Test("A quality change that began playing plays on when the new item is ready")
    func playingQualityChangePlaysOn() {
        let vm = PlaybackViewModel()
        vm.isQualityChangePending = false
        vm.playsAfterQualityChange = true

        vm.qualityItemDidBecomeReady(readyItem(), seekTo: 0)

        #expect(vm.isPlaying)
    }

    @Test("A sleep timer firing while the next video loads waits to pause it")
    func sleepTimerBetweenVideosArmsPause() {
        let vm = PlaybackViewModel()
        vm.isLoading = true

        vm.sleepTimerFired()

        #expect(vm.sleepTimerPauseObserver != nil)
        #expect(!vm.isPlaying)
    }

    @Test(
        "The display cap for Auto is the screen's shorter side",
        arguments: [
            (CGRect(x: 0, y: 0, width: 3840, height: 2160), 2160),
            (CGRect(x: 0, y: 0, width: 1920, height: 1080), 1080),
            (CGRect(x: 0, y: 0, width: 1080, height: 1920), 1080),
        ])
    func displayCapIsShorterSide(nativeBounds: CGRect, cap: Int) {
        #expect(PlaybackViewModel.displayMaxVideoHeight(nativeBounds: nativeBounds) == cap)
    }

    @Test("Without a screen the display cap for Auto is 2160")
    func displayCapWithoutScreen() {
        #expect(PlaybackViewModel.displayMaxVideoHeight(nativeBounds: nil) == 2160)
    }
}
