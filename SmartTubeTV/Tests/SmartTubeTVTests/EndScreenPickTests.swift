import Testing
import UIKit

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Choosing an end card with the remote")
@MainActor
struct EndScreenPickTests {
    private func playerAtEndScreen() -> PlaybackViewModel {
        let vm = PlaybackViewModel()
        vm.endCards = ["a", "b"].map {
            EndCard(
                id: $0, style: .video, videoId: $0, title: "Next", thumbnailURL: nil,
                left: 0, top: 0, width: 10, aspectRatio: 16.0 / 9.0, startMs: 90_000, endMs: 100_000)
        }
        vm.updateEndScreen(at: 95)
        return vm
    }

    @Test("Up or Down highlights the first card, then lets go of it")
    func verticalPressEntersThenLeaves() {
        let vm = playerAtEndScreen()

        vm.enterOrLeaveEndScreenCards()
        #expect(vm.endScreenPick == 0)
        #expect(!vm.leftEndScreenCards)

        vm.enterOrLeaveEndScreenCards()
        #expect(vm.endScreenPick == nil)
        #expect(vm.leftEndScreenCards)
    }

    @Test("The next end screen can be entered again")
    func newEndScreenForgetsLeaving() {
        let vm = playerAtEndScreen()
        vm.enterOrLeaveEndScreenCards()
        vm.enterOrLeaveEndScreenCards()

        vm.updateEndScreen(at: 10)
        vm.updateEndScreen(at: 95)

        #expect(!vm.leftEndScreenCards)
    }

    @Test("A click doesn't wait for a swipe of the app's own, only AVKit waits")
    func shortcutsDontBlockEachOther() throws {
        let view = UIView()
        let click = TVNativePressShortcut(.select, on: view) {}
        let swipe = TVNativePressShortcut(swipe: .right, on: view) {}
        let recognizers = try #require(view.gestureRecognizers)
        let (clickRecognizer, swipeRecognizer) = (recognizers[0], recognizers[1])

        #expect(!swipe.gestureRecognizer(swipeRecognizer, shouldBeRequiredToFailBy: clickRecognizer))
        #expect(click.gestureRecognizer(clickRecognizer, shouldBeRequiredToFailBy: UITapGestureRecognizer()))
    }
}
