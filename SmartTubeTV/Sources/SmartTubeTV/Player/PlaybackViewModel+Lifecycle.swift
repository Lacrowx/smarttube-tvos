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

    /// The player was closed: everything `stop()` ends, plus the sleep timer, the load and the
    /// item itself. Nothing reopens this view model's video afterwards.
    public func close() {
        // First: AVKit updates its controls for the pause and the missing item on the main
        // thread, which blocked every press for 4 seconds on an Apple TV.
        detachPlayerView?()
        stop()
        setSleepTimer(minutes: nil)
        sleepTimerPauseObserver = nil
        session.end()
        parkedVideoId = nil
        stage.removeItem()
    }

    /// Call when the app returns to the foreground and this PlayerView is the visible one.
    /// Resumes only if it was playing before the background transition.
    public func handleForeground() {
        let resumes = resumesInForeground
        resumesInForeground = false
        guard player.currentItem != nil else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            playerLog.error("AVAudioSession reactivation failed: \(error.localizedDescription)")
        }
        // `handleBackground()` paused it, or the system did and `isPlaying` stayed true.
        if resumes || isPlaying, player.rate == 0 {
            isPlaying = true
            player.rate = Float(effectivePlaybackSpeed)
            playerLog.notice("[handleForeground] resumed player after foreground transition")
        }
    }

    /// Call when the app enters the background. Pauses playback: the app has no background
    /// audio mode.
    public func handleBackground() {
        // Nothing may start playing in the background.
        cancelUpNext()
        // Apple's player owns its play/pause: it stays paused on return.
        resumesInForeground = isPlaying && !transportIsSystemOwned
        guard isPlaying else { return }
        // Before the pause: the rate observer takes a drop while `isPlaying` for a stall and
        // restarts the video, here in the background.
        isPlaying = false
        player.pause()
        updateNowPlayingPlayback()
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
            tracker.checkpointOnLeaving(position: currentTime, duration: duration)
        }
        session.suspend()
        player.pause()
        controlsTimer?.cancel()
        // The recommendation would start playing under the page.
        cancelUpNext()
        // The rate observer's recovery can restart a retry after suspend(); re-established in resume().
        rateObserver?.invalidate()
        rateObserver = nil
        // The failure observer can start a retry too.
        stopPlaybackFailureObservers()
        // An interruption that ends under the page would start the video there.
        stopAudioSessionObserver()
        updateNowPlayingPlayback()
        // Deregister from the global command center so a suspended VM never
        // handles the remote's Play while another VM is the active player.
        removeOwnRemoteCommandTargets()
    }

    /// Keeps the video autoplay or Next moved on to, and resumes only if it was playing, so an
    /// intentional pause is not overridden.
    func returnFromPage() {
        if restartLoadStoppedBySuspend() { return }
        guard let current = currentVideo, player.currentItem != nil else { return }
        playerLog.notice("[returnFromPage] back on \(current.id)")
        if wasPlayingBeforeSuspend {
            resume()
        } else {
            reattach()
        }
    }

    /// Back on the player after `suspend()` stopped a load, a reload or a quality change before
    /// its item played: loads the video again, where it was. False when nothing was stopped.
    public func restartLoadStoppedBySuspend() -> Bool {
        guard session.stoppedBySuspend, let video = currentVideo else { return false }
        reloadWhereItWas(video)
        return true
    }

    func reloadWhereItWas(_ video: Video) {
        let position = currentTime
        load(video: video)
        if position > 0 { session.savedPositionToRestore = position }
    }

    /// Resumes playback after a `suspend()`. If the player has no current item
    /// (e.g. `stop()` was called), this is a no-op — use `load(video:)` instead.
    public func resume() {
        guard player.currentItem != nil else {
            playerLog.notice("[resume] no item — skipping resume")
            return
        }
        playerLog.notice("[resume] resume() called — currentVideo=\(self.currentVideo?.id ?? "nil")")
        setupRemoteCommandCenter()
        // Re-establish the rate KVO observer (invalidated in suspend()) so isPlaying
        // stays in sync with the player again for this resumed session.
        setupRateObserver()
        setupPlaybackFailureObservers()
        player.rate = Float(effectivePlaybackSpeed)
        session.resume()
        showControls()
        updateNowPlayingPlayback()
    }
}
