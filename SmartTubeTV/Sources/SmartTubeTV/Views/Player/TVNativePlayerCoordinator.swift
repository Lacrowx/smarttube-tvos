import AVKit
import SmartTubeCore

private let nativeLog = AppLogger(category: "NativePlayer")

// MARK: - Coordinator

extension TVNativePlayerView {
    @MainActor
    final class Coordinator: NSObject, @preconcurrency AVPlayerViewControllerDelegate {
        /// AVKit's loading spinner on tvOS 26 and later.
        private static let spinnerClassName = "AVLoadingIndicatorView"

        let services: AppServices
        let overlayModel = TVNativeOverlayModel()
        private let segmentStrip = TVSegmentMarkerStrip()
        private(set) weak var vm: PlaybackViewModel?
        private(set) weak var controller: AVPlayerViewController?
        private weak var player: AVPlayer?
        private var itemObservation: NSKeyValueObservation?
        private(set) var lastState: TVNativePlayerState?
        private(set) var actions: TVNativePlayerActions?
        /// The playing video, for the Watch Later and playlist actions.
        private(set) var video: Video?
        private var displayID: ObjectIdentifier?
        private var subtitleCheck: Task<Void, Never>?
        private var chapterShortcut: TVNativePressShortcut?
        /// Select for the end screen, the Up Next card and a segment's button: one recognizer, as two
        /// on the same press run in no set order.
        private var selectShortcut: TVNativePressShortcut?
        /// What `selectShortcut` does, decided when the press starts (`selectAction`).
        private var selectTarget: (() -> Void)?
        /// Left and Right (clicks or swipes) highlight an end card, and so does the first Up or
        /// Down; Select opens it.
        var endScreenShortcuts: [TVNativePressShortcut] = []
        /// AVKit's full-width focus container: the video while the transport bar is hidden, the
        /// scrubber while it shows.
        var videoOrScrubberFocused: Bool {
            get { overlayModel.videoOrScrubberFocused }
            set { if newValue != videoOrScrubberFocused { overlayModel.videoOrScrubberFocused = newValue } }
        }
        /// Whether the transport bar has Undo Skip now.
        private var hasReturnItem = false
        private var focusObservation: Task<Void, Never>?
        /// Back closes Stats for Nerds before it closes the player.
        private var statsShortcut: TVNativePressShortcut?

        init(services: AppServices) { self.services = services }

        func attach(controller: AVPlayerViewController, player: AVPlayer) {
            self.controller = controller
            self.player = player
            displayID = ObjectIdentifier(controller)
            controller.delegate = self
            chapterShortcut = TVNativePressShortcut(.upArrow, on: controller.view) { [weak self] in
                guard let vm = self?.vm, vm.hasNextChapter else { return }
                nativeLog.notice("[native] Up → next chapter")
                vm.skipToNextChapter()
            }
            statsShortcut = TVNativePressShortcut(.menu, on: controller.view) { [weak self] in
                self?.vm?.toggleStatsForNerds()
            }
            // Also while the transport bar shows: the stats close before the controls do.
            statsShortcut?.receivesPress = { true }
            selectShortcut = TVNativePressShortcut(.select, on: controller.view) { [weak self] in
                self?.selectTarget?()
            }
            selectShortcut?.receivesPress = { [weak self] in
                guard let self else { return false }
                selectTarget = selectAction()
                return selectTarget != nil
            }
            attachEndScreenShortcuts(to: controller.view)
            focusObservation = Task { [weak self] in
                for await note in NotificationCenter.default.notifications(named: UIFocusSystem.didUpdateNotification) {
                    let context = note.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext
                    self?.focusMoved(to: context?.nextFocusedView)
                }
            }
            itemObservation = player.observe(\.currentItem, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.itemChanged() }
            }
        }

        func detach() {
            itemObservation = nil
            focusObservation?.cancel()
            subtitleCheck?.cancel()
            controller = nil
            if let displayID { PlayerDisplayMatcher.shared.release(displayID) }
        }

        func apply(
            _ state: TVNativePlayerState, vm: PlaybackViewModel, actions: TVNativePlayerActions, video: Video
        ) {
            self.vm = vm
            self.actions = actions
            self.video = video
            reportDisplay()
            guard state != lastState, let controller else { return }
            let previous = lastState
            lastState = state

            if (previous?.hasError ?? false) != state.hasError { setSpinnerHidden(state.hasError) }
            if previous?.menuState != state.menuState { rebuildMenus() }
            updateReturnItem()
            let countsAppeared = (previous?.voteCounts == nil) != (state.voteCounts == nil)
            if controller.customInfoViewControllers.isEmpty || previous?.description != state.description
                || countsAppeared
            {
                controller.customInfoViewControllers = infoControllers(for: state, vm: vm)
            }
            if previous?.chapters != state.chapters {
                TVNativeChapterMarkers.apply(state.chapters, to: player?.currentItem)
            }
            chapterShortcut?.isEnabled =
                state.upSkipsToNextChapter && !state.chapters.isEmpty && state.endScreenPickCount == 0
            selectShortcut?.isEnabled =
                state.endScreenPick != nil || state.upNextVideoId != nil || state.segmentButton != nil
            for shortcut in endScreenShortcuts { shortcut.isEnabled = state.endScreenPickCount > 0 }
            statsShortcut?.isEnabled = state.statsVisible
            segmentStrip.spans = state.segmentMarkers
            // AVKit may build or rebuild its progress bar at any time; a no-op while attached.
            segmentStrip.attach(in: controller.view)
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            willTransitionToVisibilityOfTransportBar visible: Bool,
            with coordinator: any AVPlayerViewControllerAnimationCoordinator
        ) {
            chapterShortcut?.transportBarVisible = visible
            overlayModel.transportBarVisible = visible
        }

        /// AVKit shows its spinner while the player has no item, also once loading has failed, and
        /// has no API to hide it.
        private func setSpinnerHidden(_ isHidden: Bool) {
            guard let controller else { return }
            UIView.find(Self.spinnerClassName, in: controller.view)?.isHidden = isHidden
        }

        private func itemChanged() {
            let item = player?.currentItem
            if item != nil { overlayModel.hadItem = true }
            reportDisplay()
            if let lastState { TVNativeChapterMarkers.apply(lastState.chapters, to: item) }
            checkSubtitles(of: item)
        }

        /// Apple's Subtitles menu lists the item's subtitle renditions (YouTube's HLS has them).
        /// When there are some, the app's own Captions menu and captions step aside.
        private func checkSubtitles(of item: AVPlayerItem?) {
            subtitleCheck?.cancel()
            overlayModel.itemHasSubtitles = false
            rebuildMenus()
            guard let asset = item?.asset else { return }
            subtitleCheck = Task { [weak self] in
                let group = try? await asset.loadMediaSelectionGroup(for: .legible)
                guard !Task.isCancelled, let self else { return }
                self.overlayModel.itemHasSubtitles = group?.options.isEmpty == false
                self.rebuildMenus()
            }
        }

        private func reportDisplay() {
            guard let controller, let window = controller.view.window, let displayID else { return }
            PlayerDisplayMatcher.shared.show(player?.currentItem?.asset, in: window, from: displayID)
        }

        private func rebuildMenus() {
            guard let controller, let vm, let lastState, let actions else { return }
            hasReturnItem = lastState.canReturnToSkipped
            controller.transportBarCustomMenuItems = menuItems(for: lastState, vm: vm, actions: actions)
        }

        /// Adds or removes the transport bar's Undo Skip. Waits while a menu or panel is open, which
        /// new menu items would close, and while a button has focus: the next press would hit another.
        func updateReturnItem() {
            guard let lastState, lastState.canReturnToSkipped != hasReturnItem,
                controller?.presentedViewController == nil, overlayModel.focusedControl == nil
            else { return }
            rebuildMenus()
        }
    }
}
