import AVFoundation

// MARK: - End of the current video
//
// Every playback route (HLS, the VP9/AV1 routes, the composition, audio-only, a re-opened parked
// item) ends with the same notification from whatever item the player holds then. One observer
// for all items, filtered to the player's current item, so a route, a quality switch or a reload
// that replaces the item cannot leave the end of the video unobserved.

extension PlaybackViewModel {
    /// Starts the end-of-video observer. Set up and torn down with the failure observers.
    func setupPlaybackEndObserver() {
        endObserverTask?.cancel()
        endObserverTask = Task { [weak self] in
            let ends = NotificationCenter.default.notifications(named: AVPlayerItem.didPlayToEndTimeNotification)
            for await note in ends {
                guard let self, !Task.isCancelled else { return }
                self.itemDidPlayToEnd(note.object)
            }
        }
    }

    func stopPlaybackEndObserver() {
        endObserverTask?.cancel()
        endObserverTask = nil
    }

    /// Runs `handlePlaybackEnd()` when `item` is the item the player holds. Other items (a
    /// replaced one, another player's) are ignored.
    func itemDidPlayToEnd(_ item: Any?) {
        guard let item = item as? AVPlayerItem, item === player.currentItem else { return }
        handlePlaybackEnd()
    }
}
