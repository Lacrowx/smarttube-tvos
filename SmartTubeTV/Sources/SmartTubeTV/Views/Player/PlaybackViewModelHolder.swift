import SmartTubeCore

/// Builds a player view's `PlaybackViewModel` on first use and keeps it. Held in `@State`: a
/// view's init runs again on every re-evaluation of the view presenting it, and a view model
/// built there each time took over the live player's remote commands and dropped them again.
@MainActor
final class PlaybackViewModelHolder {
    private var viewModel: PlaybackViewModel?

    func viewModel(api: InnerTubeAPI) -> PlaybackViewModel {
        if let viewModel { return viewModel }
        let created = PlaybackViewModel(api: api)
        viewModel = created
        return created
    }
}
