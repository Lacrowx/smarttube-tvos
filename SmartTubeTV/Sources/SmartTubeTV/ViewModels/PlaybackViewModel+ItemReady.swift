import AVFoundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

// MARK: - Shared bookkeeping for a new player item

extension PlaybackViewModel {
    /// Runs when a route's new item reaches `.readyToPlay`: ends a quality change or reload under
    /// way, takes the item's duration, restores the saved position, loads the audio tracks and
    /// dismisses the spinner. Releases another route's remux server or playlist loader.
    func itemBecameReady(_ item: AVPlayerItem) {
        releaseRouteHelpers(notServing: item)
        isQualityChangePending = false
        adoptDuration(of: item)
        if let pos = session.savedPositionToRestore, pos > 0 {
            session.savedPositionToRestore = nil
            seek(to: pos)
        }
        loadAudioTracks(from: item)
        isLoading = false
    }

    /// Takes `item`'s duration: the API metadata may be missing or wrong, and a duration of 0
    /// breaks scrubbing. Some HLS streams report an invalid duration at `.readyToPlay` and
    /// deliver it once the playlist is parsed, so then it watches for the first valid value.
    private func adoptDuration(of item: AVPlayerItem) {
        let itemDuration = item.duration.seconds
        if itemDuration.isFinite && itemDuration > 0 {
            let previous = duration
            duration = itemDuration
            playerLog.notice(
                "[duration] updated from AVPlayerItem: \(String(format: "%.1f", itemDuration))s (was \(String(format: "%.1f", previous))s from metadata)"
            )
        } else if duration == 0 {
            durationObserverTask?.cancel()
            // Holds neither the view model nor the item while waiting: a live stream never
            // reports a duration, and this must not keep a closed player alive.
            durationObserverTask = Task { [weak self, weak item] in
                guard let durations = item?.firstValidDurationStream else { return }
                for await seconds in durations {
                    guard let self, let item, !Task.isCancelled, item === self.player.currentItem else { return }
                    let previous = self.duration
                    self.duration = seconds
                    playerLog.notice(
                        "[duration] deferred KVO update: \(String(format: "%.1f", seconds))s (was \(String(format: "%.1f", previous))s)"
                    )
                    return
                }
            }
        }
    }

    /// Recovers from a quality switch whose new item failed: fetches fresh stream URLs and
    /// reloads where it stopped. The quality change ends whatever the outcome. Runs as the load's
    /// retry, so a new load, `stop()` and `suspend()` end it, and it never runs beside another.
    func recoverFailedQualitySwitch(video: Video, error: Error?) {
        let hold = positionHoldTicket
        session.exhaustiveRetryTask?.cancel()
        session.exhaustiveRetryTask = loadBoundTask { [weak self] in
            guard let self else { return }
            await preloadCache.invalidatePlayerInfo(for: video.id)
            HLSManifestCache.shared.invalidate(for: video.id)
            await retryWith403Recovery(video: video, originalError: error)
            endPositionHold(hold)
        }
    }
}
