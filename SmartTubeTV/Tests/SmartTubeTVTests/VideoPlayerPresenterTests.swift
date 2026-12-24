import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("A video picked outside the app")
@MainActor
struct VideoPlayerPresenterTests {
    private let first = PlaybackFixtures.video("first")
    private let second = PlaybackFixtures.video("second")

    /// A player opened with `first` that shows `shown` now.
    private func openPlayer(showing shown: Video?) -> (presenter: VideoPlayerPresenter, opening: UUID?) {
        let presenter = VideoPlayerPresenter()
        presenter.play(first)
        presenter.videoOnScreen = shown?.id
        return (presenter, presenter.opening?.id)
    }

    @Test("Another video gets a new player")
    func anotherVideo() {
        let (presenter, before) = openPlayer(showing: first)
        presenter.playFromOutside(second)
        #expect(presenter.opening?.video.id == "second")
        #expect(presenter.opening?.id != before)
    }

    @Test("The video on screen plays on, also when autoplay started it")
    func videoOnScreen() {
        for shown in [first, second] {
            let (presenter, before) = openPlayer(showing: shown)
            presenter.playFromOutside(shown)
            #expect(presenter.opening?.id == before)
        }
    }

    @Test("The video the player started with plays again once another took its place")
    func playerPlayedOn() {
        let (presenter, before) = openPlayer(showing: second)
        presenter.playFromOutside(first)
        #expect(presenter.opening?.video.id == "first")
        #expect(presenter.opening?.id != before)
    }

    @Test("It comes out from under a page over the player")
    func underPage() {
        let (presenter, before) = openPlayer(showing: nil)
        presenter.playFromOutside(first)
        #expect(presenter.opening?.id != before)
    }

    @Test("A closed player's video opens again")
    func closedPlayer() {
        let (presenter, before) = openPlayer(showing: first)
        presenter.isOpen = false
        presenter.playFromOutside(first)
        #expect(presenter.isOpen)
        #expect(presenter.opening?.id != before)
    }
}
