import AVFoundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

// MARK: - Shared bookkeeping for a new player item

extension PlaybackViewModel {
    /// Runs when a route's new item reaches `.readyToPlay`: ends a quality change or reload under
    /// way, takes the item's duration, restores the saved position, loads the audio tracks and
    /// dismisses the spinner. Releases another route's remux server or playlist loader.
    func itemBecameReady(_ item: AVPlayerItem, for load: PlaybackSession) {
        load.releaseRouteHelpers(notServing: item)
        load.isQualityChangePending = false
        adoptDuration(of: item, for: load)
        if let pos = load.savedPositionToRestore, pos > 0 {
            load.savedPositionToRestore = nil
            seek(to: pos)
        }
        load.audio.loadAudioTracks(from: item)
        load.isLoading = false
    }

    /// Takes `item`'s duration: the API metadata may be missing or wrong, and a duration of 0
    /// breaks scrubbing. Some HLS streams report an invalid duration at `.readyToPlay` and
    /// deliver it once the playlist is parsed, so then it watches for the first valid value.
    private func adoptDuration(of item: AVPlayerItem, for load: PlaybackSession) {
        let itemDuration = item.duration.seconds
        if itemDuration.isFinite && itemDuration > 0 {
            let previous = load.duration
            load.duration = itemDuration
            playerLog.notice(
                "[duration] updated from AVPlayerItem: \(String(format: "%.1f", itemDuration))s (was \(String(format: "%.1f", previous))s from metadata)"
            )
        } else if load.duration == 0 {
            load.durationObserverTask?.cancel()
            // Holds neither the view model nor the item while waiting: a live stream never
            // reports a duration, and this must not keep a closed player alive.
            load.durationObserverTask = load.run { [weak self, weak item] in
                guard let durations = item?.firstValidDurationStream else { return }
                for await seconds in durations {
                    guard let self, let item, !Task.isCancelled, item === self.player.currentItem else { return }
                    let previous = load.duration
                    load.duration = seconds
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
    func recoverFailedQualitySwitch(for load: PlaybackSession, error: Error?) {
        let hold = load.positionHoldTicket
        load.retry { [weak self] in
            guard let self else { return }
            await preloadCache.invalidatePlayerInfo(for: load.video.id)
            HLSManifestCache.shared.invalidate(for: load.video.id)
            await retryWith403Recovery(for: load, originalError: error)
            load.endPositionHold(hold)
        }
    }
}
