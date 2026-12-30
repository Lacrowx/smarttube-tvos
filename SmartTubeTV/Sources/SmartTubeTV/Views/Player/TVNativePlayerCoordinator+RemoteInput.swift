import AVKit

// MARK: - Remote input

extension TVNativePlayerView.Coordinator {
    func attachEndScreenShortcuts(to view: UIView) {
        for step in [-1, 1] {
            let move: () -> Void = { [weak self] in self?.vm?.moveEndScreenPick(by: step) }
            endScreenShortcuts.append(
                TVNativePressShortcut(step < 0 ? .leftArrow : .rightArrow, on: view, action: move))
            endScreenShortcuts.append(
                TVNativePressShortcut(swipe: step < 0 ? .left : .right, on: view, action: move))
        }
        for shortcut in endScreenShortcuts {
            shortcut.receivesPress = { [weak self] in self?.endScreenTakesPresses ?? false }
        }
        for isUp in [true, false] {
            let enterOrLeave: () -> Void = { [weak self] in self?.vm?.enterOrLeaveEndScreenCards() }
            let shortcuts = [
                TVNativePressShortcut(isUp ? .upArrow : .downArrow, on: view, action: enterOrLeave),
                TVNativePressShortcut(swipe: isUp ? .up : .down, on: view, action: enterOrLeave),
            ]
            for shortcut in shortcuts {
                shortcut.receivesPress = { [weak self] in self?.endScreenTakesVerticalPress(isUp: isUp) ?? false }
            }
            endScreenShortcuts += shortcuts
        }
    }

    /// Up or Down leads onto the cards and off them again. Once the video has ended the bubble
    /// sits above the transport bar, so only Up leads to it: from the bar's buttons, and from the
    /// scrubber until the cards were left once, or Up would never reach the buttons.
    private func endScreenTakesVerticalPress(isUp: Bool) -> Bool {
        guard let vm else { return false }
        if vm.endScreenPick != nil { return endScreenTakesPresses }
        guard overlayModel.transportBarVisible else { return !vm.leftEndScreenCards }
        guard isUp, vm.playbackHasEnded else { return false }
        return overlayModel.focusedControl != nil || (videoOrScrubberFocused && !vm.leftEndScreenCards)
    }

    /// What Select does now, first match: opens the highlighted end card, plays the Up Next
    /// video, skips the segment or goes back to it. Nil leaves the press to AVKit.
    func selectAction() -> (() -> Void)? {
        guard let vm, let state = lastState else { return nil }
        if state.endScreenPick != nil, endScreenTakesPresses {
            return { [weak self] in vm.chooseEndScreenPick { page in self?.actions?.openPage(page) } }
        }
        // AVKit shows the transport bar when the video ends, with the scrubber focused; a
        // focused button, tab or info-panel card keeps Select.
        if state.upNextVideoId != nil, state.endScreenPick == nil, videoOrScrubberFocused {
            return { vm.playUpNextNow() }
        }
        if let button = state.segmentButton, overlayModel.showsSegmentButton(for: vm) {
            return { vm.press(button) }
        }
        return nil
    }

    /// The end-screen bubble takes presses while the transport bar is hidden, and once the
    /// video has ended: AVKit then shows the bar with the scrubber focused, or keeps focus on
    /// the button it was on, from where Up highlights a card.
    private var endScreenTakesPresses: Bool {
        guard let vm else { return false }
        return !overlayModel.transportBarVisible
            || (vm.playbackHasEnded && (videoOrScrubberFocused || vm.endScreenPick != nil))
    }

    /// AVKit labels none of the transport bar's icon buttons; the overlay shows the focused
    /// one's name above it. Wider controls (the info panel's tabs, menu rows) show their own.
    func focusMoved(to view: UIView?) {
        defer { updateReturnItem() }
        overlayModel.panelOverPlayer = controller?.presentedViewController != nil
        guard let view, let controller, view.isDescendant(of: controller.view) else {
            videoOrScrubberFocused = false
            overlayModel.focusedControl = nil
            return
        }
        videoOrScrubberFocused = view.bounds.width >= controller.view.bounds.width
        if !videoOrScrubberFocused { vm?.endScreenPick = nil }
        guard let overlay = controller.contentOverlayView, view.bounds.width <= Self.iconButtonMaxWidth,
            let label = view.accessibilityLabel, !label.isEmpty
        else {
            overlayModel.focusedControl = nil
            return
        }
        overlayModel.focusedControl = TVNativeFocusedControl(
            label: label, frame: view.convert(view.bounds, to: overlay))
    }

    private static let iconButtonMaxWidth: CGFloat = 140
}
