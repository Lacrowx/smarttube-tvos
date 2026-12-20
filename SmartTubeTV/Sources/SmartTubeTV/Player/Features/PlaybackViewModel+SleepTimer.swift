import AVFoundation

// MARK: - Sleep timer

extension PlaybackViewModel {
    /// Pauses playback when the sleep timer ends. Between two videos (the next one loading, or
    /// the last one ended) nothing is playing yet, and the next video starts itself once it is
    /// ready: it is paused as soon as it starts.
    func sleepTimerFired() {
        player.pause()
        isPlaying = false
        let ended = duration > 0 && currentTime >= duration - 1
        guard isLoading || ended || player.currentItem?.status != .readyToPlay else { return }
        sleepTimerPauseObserver = player.observe(\.rate, options: [.new]) { [weak self] _, change in
            guard let rate = change.newValue, rate != 0 else { return }
            Task { @MainActor [weak self] in
                guard let self, self.sleepTimerPauseObserver != nil else { return }
                self.sleepTimerPauseObserver = nil
                self.player.pause()
                self.isPlaying = false
            }
        }
    }
}
