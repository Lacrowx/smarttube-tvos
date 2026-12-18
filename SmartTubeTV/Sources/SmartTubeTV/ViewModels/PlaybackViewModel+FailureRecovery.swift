import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Recovering from a stream that fails mid-play
//
// Now and then the CDN refuses part of a stream partway through a video (seen as
// NSURLErrorDomain -1013, "authentication required", 13 minutes into a 3-hour video).
// AVFoundation then stops playback with the item still "ready to play", and Apple's player
// shows the stop as a pause, so the video froze with no error and nothing retried. This reloads
// the video where it stopped, with fresh stream URLs.
//
// A paused video's stream fails too when the app comes back after a long time in the
// background: its stream URLs have expired (HTTP 403). The screen then stayed black with no
// sign of the player.

extension PlaybackViewModel {
    /// Starts watching for mid-play failures and logging the player's stream errors. Set up and
    /// torn down alongside the rate observer.
    func setupPlaybackFailureObservers() {
        stopPlaybackFailureObservers()
        setupPlaybackEndObserver()
        playbackFailureObserverTask = Task { [weak self] in
            let failures = NotificationCenter.default.notifications(
                named: AVPlayerItem.failedToPlayToEndTimeNotification)
            for await note in failures {
                guard let self, !Task.isCancelled else { return }
                guard let item = note.object as? AVPlayerItem else { continue }
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                self.recoverFromPlaybackFailure(of: item, error: error, trigger: "failed to play to end")
            }
        }
        // The error log names the HTTP status and server, which the failure's error does not.
        errorLogObserverTask = Task { [weak self] in
            let entries = NotificationCenter.default.notifications(named: AVPlayerItem.newErrorLogEntryNotification)
            for await note in entries {
                guard let self, !Task.isCancelled else { return }
                guard let item = note.object as? AVPlayerItem, item === self.player.currentItem,
                    let event = item.errorLog()?.events.last
                else { continue }
                playerLog.notice("[stream error] \(Self.summary(of: event))")
            }
        }
        // A paused item that fails changes no rate and posts no failedToPlayToEndTime.
        itemStatusObserver = player.observe(\.currentItem?.status, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, let item = self.failedItem else { return }
                self.recoverFromPlaybackFailure(
                    of: item, error: item.error, trigger: "item failed", wasPlaying: self.isPlaying)
            }
        }
    }

    /// The player's item, if it has failed.
    var failedItem: AVPlayerItem? {
        player.currentItem.flatMap { environment.itemStatuses.status(of: $0) == .failed ? $0 : nil }
    }

    func stopPlaybackFailureObservers() {
        stopPlaybackEndObserver()
        playbackFailureObserverTask?.cancel()
        playbackFailureObserverTask = nil
        errorLogObserverTask?.cancel()
        errorLogObserverTask = nil
        itemStatusObserver?.invalidate()
        itemStatusObserver = nil
    }

    /// Reloads the current video where it stopped after `item`'s stream failed while playing,
    /// until `PlaybackFailureRecovery`'s budget for the video is spent. A video that was paused
    /// (`wasPlaying` false) stays paused after the reload.
    func recoverFromPlaybackFailure(of item: AVPlayerItem, error: Error?, trigger: String, wasPlaying: Bool = true) {
        // Only an item that has played: a stream still loading or a fallback attempt has its own
        // failure handling, and so have a quality change and a reload under way.
        guard item === player.currentItem, item === playingItem, let video = currentVideo,
            !isLoading, !isQualityChangePending
        else { return }
        let reason = error.map { "\(($0 as NSError).domain) \(($0 as NSError).code)" } ?? "no error"
        let failure = "[recovery] \(trigger) at \(Int(currentTime))s (\(reason)): \(video.id)"
        guard failureRecovery.shouldReload(videoId: video.id, now: Date()) else {
            let reloads = PlaybackFailureRecovery.maximumReloads
            logStep("\(failure) already reloaded \(reloads) times, leaving it stopped", failed: true)
            return
        }
        noteMidPlayFailure(of: route?.answeringSource)
        logStep("\(failure) reloading where it stopped")
        // Set here, not in the task: it keeps the position while the new item loads, and makes
        // the second signal of this same failure a no-op.
        let hold = beginPositionHold()
        session.startsPaused = !wasPlaying
        session.videoLoadStartedAt = Date()
        session.exhaustiveRetryTask?.cancel()
        session.exhaustiveRetryTask = loadBoundTask { [weak self] in
            guard let self else { return }
            await self.reloadAfterFailure(video: video, error: error)
            self.endPositionHold(hold)
        }
    }

    private func reloadAfterFailure(video: Video, error: Error?) async {
        guard isCurrentLoad(video) else { return }
        // The failed URLs may stay refused, so every path below must fetch new ones.
        await invalidateStreamCaches(for: video.id)
        guard isCurrentLoad(video) else { return }
        let isLive = playerInfo?.video.isLive ?? video.isLive
        session.savedPositionToRestore = ReloadPosition.resume(
            current: currentTime, pending: session.savedPositionToRestore, isLive: isLive)
        // The VP9/AV1 paths first, as on a normal load, so the reload keeps the quality. They
        // play VisionOS's answer, unless the network is blocked.
        if !session.refusedSources.contains(.visionOS) || session.blockedWithoutHLS,
            await tryTVPreferredCodecPlayback(video: video)
        {
            return
        }
        await reloadInPlace(video: video, originalError: error)
    }

    /// A client's stream failing again after a reload with fresh URLs is refused for the rest of
    /// the load: some videos' files are refused for a while, and another client's may play.
    private func noteMidPlayFailure(of source: FallbackSource?) {
        guard let source else { return }
        if session.sourcesFailedMidPlay.insert(source).inserted { return }
        session.refusedSources.insert(source)
        logStep("[recovery] \(source.profile.name) refused again — the reload asks another source")
    }

    /// One error-log entry for the device log: status, domain, comment, server and itag.
    private static func summary(of event: AVPlayerItemErrorLogEvent) -> String {
        let source = event.uri.flatMap { URL(string: $0) }?.logDescription ?? "?"
        return "status=\(event.errorStatusCode) \(event.errorDomain) \(event.errorComment ?? "") from \(source)"
    }
}
