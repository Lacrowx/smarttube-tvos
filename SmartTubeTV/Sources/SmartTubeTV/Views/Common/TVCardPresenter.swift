import SmartTubeCore
import SwiftUI

// MARK: - TVCardPresenter
//
// Shows a video card's alert ("Saved to Watch Later"), playlist picker and Add to Sidebar once, at the root,
// instead of one `.alert` and one `.sheet` per card: SwiftUI merges every card's sheet and
// alert preferences on each focus move, so per-card modifiers cost scroll time on every card
// that has been built (measured ~12% of main-thread time per press in the simulator).

@MainActor
@Observable
final class TVCardPresenter {
    struct PlaylistPickerRequest: Identifiable {
        let id = UUID()
        let mode: PlaylistActions.Mode
        let video: Video
        let sourcePlaylistId: String?
    }

    var alert: DownloadAlertItem?
    /// A video to find a place for in the sidebar.
    var sidebarVideo: SidebarEntry?
    var playlistPicker: PlaylistPickerRequest? {
        didSet { if playlistPicker != nil { isPickerOnScreen = true } }
    }
    /// Until the picker has closed completely: an alert asked for before that never shows.
    @ObservationIgnored private var isPickerOnScreen = false
    @ObservationIgnored private var outcomeBehindPicker: PlaylistActions.Outcome?

    func show(_ outcome: PlaylistActions.Outcome) {
        if isPickerOnScreen {
            outcomeBehindPicker = outcome
        } else {
            alert = DownloadAlertItem(title: outcome.title, message: outcome.message)
        }
    }

    func pickerDidClose() {
        isPickerOnScreen = false
        guard let outcome = outcomeBehindPicker else { return }
        outcomeBehindPicker = nil
        show(outcome)
    }
}

extension View {
    /// Installs the shared card presenter and shows its alert, playlist picker and Add to Sidebar.
    func tvCardPresenter(_ presenter: TVCardPresenter, api: InnerTubeAPI) -> some View {
        @Bindable var presenter = presenter
        return
            self
            .environment(presenter)
            .alert(item: $presenter.alert) { item in
                Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
            }
            .sheet(item: $presenter.playlistPicker, onDismiss: presenter.pickerDidClose) { request in
                PlaylistPickerSheet(
                    mode: request.mode, video: request.video, sourcePlaylistId: request.sourcePlaylistId, api: api,
                    onFinished: { presenter.show($0) })
            }
            .sheet(item: $presenter.sidebarVideo) { AddVideoToSidebarSheet(video: $0) }
    }
}

private struct AddVideoToSidebarSheet: View {
    let video: SidebarEntry
    @Environment(SettingsStore.self) private var store

    var body: some View {
        AddToLayoutSheet(source: video, layout: store.settings.tvSidebarLayout)
    }
}

extension View {
    /// A card presenter of its own, for pages shown in a full-screen cover. SwiftUI shows an alert
    /// or sheet of a view that is presenting a cover only after that cover closes, so the root's
    /// presenter can't show anything for cards on these pages.
    func ownTVCardPresenter() -> some View {
        modifier(OwnTVCardPresenter())
    }
}

private struct OwnTVCardPresenter: ViewModifier {
    @Environment(\.innerTubeAPI) private var api
    @State private var presenter = TVCardPresenter()

    func body(content: Content) -> some View {
        content.tvCardPresenter(presenter, api: api)
    }
}
