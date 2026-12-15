import SmartTubeCore
import SwiftUI

// MARK: - TVCardPresenter
//
// Shows a video card's alert ("Saved to Watch Later") and playlist picker once, at the root,
// instead of one `.alert` and one `.sheet` per card: SwiftUI merges every card's sheet and
// alert preferences on each focus move, so per-card modifiers cost scroll time on every card
// that has been built (measured ~12% of main-thread time per press in the simulator).

@MainActor
@Observable
final class TVCardPresenter {
    struct PlaylistPickerRequest: Identifiable {
        let id = UUID()
        let mode: PlaylistPickerSheet.Mode
        let video: Video
        let sourcePlaylistId: String?
        let onFinished: (Result<PlaylistInfo, Error>) -> Void
    }

    var alert: DownloadAlertItem?
    var playlistPicker: PlaylistPickerRequest?
}

extension View {
    /// Installs the shared card presenter and shows its alert and playlist picker.
    func tvCardPresenter(_ presenter: TVCardPresenter, api: InnerTubeAPI) -> some View {
        @Bindable var presenter = presenter
        return
            self
            .environment(presenter)
            .alert(item: $presenter.alert) { item in
                Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
            }
            .sheet(item: $presenter.playlistPicker) { request in
                PlaylistPickerSheet(
                    mode: request.mode, video: request.video, sourcePlaylistId: request.sourcePlaylistId, api: api,
                    onFinished: request.onFinished)
            }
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
