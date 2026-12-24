import AVKit
import SmartTubeCore
import SwiftUI

// MARK: - TVNativePlayerView

/// Apple's player (AVPlayerViewController) around the view model's AVPlayer. Decoding, stream
/// selection and the HLS proxies are untouched; only the controls change.
struct TVNativePlayerView: UIViewControllerRepresentable {
    let vm: PlaybackViewModel
    let state: TVNativePlayerState
    let actions: TVNativePlayerActions
    /// Shown (thumbnail + title) until the first item exists.
    let video: Video
    @Environment(AppServices.self) private var services

    func makeCoordinator() -> Coordinator { Coordinator(services: services) }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        TVScanStartCorrection.installOnce()
        let controller = AVPlayerViewController()
        controller.player = vm.player
        // AVKit's play/pause must not look like a stall to the view model (it would resume).
        vm.transportIsSystemOwned = true
        vm.saveChannelPlaybackSpeeds = actions.saveChannelPlaybackSpeeds
        vm.detachPlayerView = { [weak controller, weak coordinator = context.coordinator] in
            coordinator?.detach()
            controller?.player = nil
        }
        // PlayerDisplayMatcher owns Match Content and the HDR10 setting.
        controller.appliesPreferredDisplayCriteriaAutomatically = false
        // The system speed menu offers the app's speeds, including the in-between steps.
        controller.speeds = AppSettings.availableSpeeds.map { speed in
            AVPlaybackSpeed(rate: Float(speed), localizedName: speed.formatted(.number.locale(.appLanguage)) + "×")
        }

        // Captions, the loading placeholder, the title and stats sit under the transport bar.
        let model = context.coordinator.overlayModel
        addOverlay(TVNativeContentOverlay(vm: vm, model: model, video: video), to: controller)
        addOverlay(
            TVNativeControlsOverlay(vm: vm, model: model, video: video), to: controller, followsSafeArea: false)

        context.coordinator.attach(controller: controller, player: vm.player)
        #if DEBUG
        PlaybackDiagnosticsDump.schedule(vm: vm)
        #endif
        return controller
    }

    /// Fills the controller's content overlay view with `page`, under the transport bar.
    private func addOverlay(
        _ page: some View, to controller: AVPlayerViewController, followsSafeArea: Bool = true
    ) {
        guard let content = controller.contentOverlayView else { return }
        let overlay = PlayerHostingController(services: services, page: page)
        if !followsSafeArea { overlay.safeAreaRegions = [] }
        overlay.view.isUserInteractionEnabled = false
        overlay.view.translatesAutoresizingMaskIntoConstraints = false
        controller.addChild(overlay)
        content.addSubview(overlay.view)
        NSLayoutConstraint.activate([
            overlay.view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            overlay.view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            overlay.view.topAnchor.constraint(equalTo: content.topAnchor),
            overlay.view.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        overlay.didMove(toParent: controller)
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        context.coordinator.apply(state, vm: vm, actions: actions, video: vm.currentVideo ?? video)
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.vm?.transportIsSystemOwned = false
        coordinator.vm?.saveChannelPlaybackSpeeds = nil
        coordinator.detach()
    }
}

// MARK: - PlayerView wiring

extension PlayerView {
    /// Apple's player for the current video; the only player view on tvOS.
    var nativePlayer: some View {
        TVNativePlayerView(
            vm: vm,
            state: TVNativePlayerState(vm: vm, video: video, settings: store.settings),
            actions: TVNativePlayerActions(
                toggleAudioOnly: {
                    vm.toggleAudioOnlyLive()
                    store.settings.audioOnlyMode = vm.isAudioOnlyMode
                },
                toggleQueueShuffle: { store.settings.queueShuffleEnabled.toggle() },
                openChannel: {
                    let channelId = vm.playerInfo?.video.channelId ?? (vm.currentVideo ?? video).channelId
                    if let channelId, !channelId.isEmpty {
                        pageOverPlayer = .channel(id: channelId)
                    }
                },
                openPage: { page in pageOverPlayer = page },
                saveChannelPlaybackSpeeds: { speeds, names in
                    store.settings.channelPlaybackSpeeds = speeds
                    store.settings.channelPlaybackSpeedNames = names
                }
            ),
            video: video
        )
    }
}
