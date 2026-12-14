import AVFoundation
import Foundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

// MARK: - Returning to and closing the player

extension PlaybackViewModel {
    /// Back on the player with its video paused (from the channel page): re-installs what
    /// `suspend()` removed without starting playback, so a press on Play is tracked again.
    public func reattach() {
        setupRemoteCommandCenter()
        setupRateObserver()
        setupPlaybackFailureObservers()
    }

    /// The player was closed: everything `stop()` ends, plus the sleep timer, the WebM remux
    /// server and the item itself. Nothing reopens this view model's video afterwards.
    public func close() {
        stop()
        // Nothing started for this player's loads may write state after this.
        session.generation &+= 1
        setSleepTimer(minutes: nil)
        sleepTimerPauseObserver = nil
        webMRemuxServer?.stop()
        webMRemuxServer = nil
        parkedVideoId = nil
        player.replaceCurrentItem(with: nil)
    }

    /// Call when the app returns to the foreground and this PlayerView is the visible one.
    /// Reactivates the AVAudioSession and resumes the player if it was playing
    /// before the interruption/background transition.
    public func handleForeground() {
        guard player.currentItem != nil else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            playerLog.error("AVAudioSession reactivation failed: \(error.localizedDescription)")
        }
        // Resume only if we consider ourselves to be in playing state.
        // isPlaying is kept in sync with player.rate via KVO, so this only fires
        // when the player was paused while still intending to play (e.g. background transition).
        if isPlaying && player.rate == 0 {
            player.rate = Float(effectivePlaybackSpeed)
            playerLog.notice("[handleForeground] resumed player after foreground transition")
        }
    }

    /// Call when the app enters the background. Pauses playback: the app has no background
    /// audio mode.
    public func handleBackground() {
        guard isPlaying else { return }
        player.pause()
        // isPlaying is synced to false by the rate KVO observer.
        playerLog.notice("[handleBackground] paused")
    }

    /// Pauses playback and saves the watch position without tearing down the AVPlayerItem.
    /// Called when the PlayerView temporarily disappears (e.g. a sheet slides over it).
    /// Use `resume()` to restart playback, or `load(video:)` to switch videos.
    public func suspend() {
        playerLog.notice(
            "[suspend] suspend() called — currentVideo=\(self.currentVideo?.id ?? "nil") currentTime=\(Int(self.currentTime))s"
        )
        if settings.historyState == .enabled, duration > 0 {
            let pos = self.currentTime
            let dur = self.duration
            Task {
                await self.tracker.checkpoint(position: pos, duration: dur)
                playerLog.notice("Saved position \(Int(pos))s for suspend")
            }
        }
        wasPlayingBeforeSuspend = isPlaying
        player.pause()
        isPlaying = false
        controlsTimer?.cancel()
        // Cancel in-flight load tasks so their @Observable state mutations do not
        // fire after the PlayerView has been removed from the SwiftUI hierarchy.
        // Without this, exhaustiveRetry callbacks crash with "No Observable object of
        // type SettingsStore found" (EXC_BREAKPOINT in EnvironmentValues.subscript.getter)
        // when a sub-view rebuilds after dismiss.
        session.loadTask?.cancel()
        session.loadTask = nil
        session.exhaustiveRetryTask?.cancel()
        session.exhaustiveRetryTask = nil
        // rateObserver's KVO closure can independently start a new exhaustiveRetryTask
        // (its "item failed" recovery) — it was never invalidated outside deinit, so it
        // kept firing after suspend() and undoing the cancellation above, recreating the
        // same crash task-190 was supposed to have fixed. Re-established in resume().
        rateObserver?.invalidate()
        rateObserver = nil
        // The failure observer can start a retry too.
        stopPlaybackFailureObservers()
        isLoading = false
        updateNowPlayingPlayback()
        // Deregister from the global command center so a suspended VM never
        // handles the remote's Play while another VM is the active player.
        removeOwnRemoteCommandTargets()
    }

    /// Resumes playback after a `suspend()`. If the player has no current item
    /// (e.g. `stop()` was called), this is a no-op — use `load(video:)` instead.
    public func resume() {
        guard player.currentItem != nil else {
            playerLog.notice("[resume] no item — skipping resume")
            return
        }
        playerLog.notice("[resume] resume() called — currentVideo=\(self.currentVideo?.id ?? "nil")")
        wasPlayingBeforeSuspend = false
        // Re-register the remote commands (removed in suspend()).
        setupRemoteCommandCenter()
        // Re-establish the rate KVO observer (invalidated in suspend()) so isPlaying
        // stays in sync with the player again for this resumed session.
        setupRateObserver()
        setupPlaybackFailureObservers()
        player.rate = Float(effectivePlaybackSpeed)
        isPlaying = true
        showControls()
        updateNowPlayingPlayback()
    }
}
