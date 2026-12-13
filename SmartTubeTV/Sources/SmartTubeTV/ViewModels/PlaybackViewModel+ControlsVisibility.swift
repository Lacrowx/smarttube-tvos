import Foundation
import SmartTubeCore
import os

private let playerLog = CrashlyticsLogger(category: "Player")

// MARK: - Controls Overlay Visibility

extension PlaybackViewModel {

    public func showControls() {
        playerLog.debug("[controls] showControls")
        controlsVisible = true
        scheduleControlsHide()
    }

    /// Cancels the auto-hide timer without hiding controls.
    /// Call this when an overlay (more menu, picker) opens so the transport
    /// controls remain visible behind the overlay for as long as it is open.
    public func cancelControlsHide() {
        playerLog.debug("[controls] cancelControlsHide — pausing auto-hide timer")
        controlsTimer?.cancel()
        controlsTimer = nil
    }

    public func toggleControls() {
        playerLog.notice("[controls] toggleControls — controlsVisible=\(self.controlsVisible)")
        if controlsVisible {
            controlsTimer?.cancel()
            controlsVisible = false
        } else {
            showControls()
        }
    }

    func scheduleControlsHide() {
        // UI-testing: when --uitesting-show-controls is active, controls must never
        // auto-hide so XCUITest can always click player.nextBtn. Any call that restarts
        // the timer (e.g. from readyToPlay → showControls()) is suppressed here.
        if ProcessInfo.processInfo.arguments.contains("--uitesting-show-controls") { return }
        let timeout = Double(settings.controlsHideTimeout)
        playerLog.debug("[controls] scheduleControlsHide — resetting \(timeout)s timer")
        controlsTimer?.cancel()
        controlsTimer = Task {
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else {
                playerLog.debug("[controls] hide suppressed (cancelled)")
                return
            }
            playerLog.debug("[controls] hiding controls")
            self.controlsVisible = false
        }
    }
}
