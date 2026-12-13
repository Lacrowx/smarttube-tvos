import Foundation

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
        setSleepTimer(minutes: nil)
        sleepTimerPauseObserver = nil
        webMRemuxServer?.stop()
        webMRemuxServer = nil
        parkedVideoId = nil
        player.replaceCurrentItem(with: nil)
    }
}
