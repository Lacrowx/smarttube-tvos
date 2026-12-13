import AVFoundation
import Foundation
import Testing
import UIKit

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

    @Test("The display cap for Auto is the window scene screen's shorter side, else 2160")
    func displayCapIsShorterSide() {
        let screen = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen }.first
        let expected = screen.map { Int(min($0.nativeBounds.width, $0.nativeBounds.height)) } ?? 2160
        #expect(PlaybackViewModel.displayMaxVideoHeight() == expected)
    }
}
