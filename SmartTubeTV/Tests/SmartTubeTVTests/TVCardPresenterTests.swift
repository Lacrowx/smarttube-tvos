import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("What a card's action tells the viewer")
@MainActor
struct TVCardPresenterTests {
    private let saved = PlaylistActions.Outcome(title: "Added", message: "To the list", notice: "Added")

    private func presenterWithPicker() -> TVCardPresenter {
        let presenter = TVCardPresenter()
        presenter.playlistPicker = TVCardPresenter.PlaylistPickerRequest(
            mode: .copy, video: Video(id: "v", title: "V", channelTitle: "C"), sourcePlaylistId: nil)
        return presenter
    }

    @Test("The picker's outcome shows once the picker has closed, and only once")
    func outcomeWaitsForThePicker() {
        let presenter = presenterWithPicker()

        presenter.show(saved)
        presenter.playlistPicker = nil
        #expect(presenter.alert == nil)

        presenter.pickerDidClose()
        #expect(presenter.alert?.title == "Added")

        presenter.alert = nil
        presenter.pickerDidClose()
        #expect(presenter.alert == nil)
    }

    @Test("An outcome that comes after the picker was closed shows at once")
    func outcomeAfterClosing() {
        let presenter = presenterWithPicker()
        presenter.playlistPicker = nil
        presenter.pickerDidClose()

        presenter.show(saved)

        #expect(presenter.alert?.message == "To the list")
    }
}
