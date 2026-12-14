import AVFoundation
import MediaPlayer
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - AVPlayer Observers

extension PlaybackViewModel {

    func setupTimeObserver() {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: nil) { [weak self] time in
            guard let self else { return }
            let seconds = time.seconds
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.player.timeControlStatus == .playing { self.playingItem = self.player.currentItem }
                guard !self.sponsorBlockManager.isSkippingSegment else { return }
                // Suspend time updates during a quality-change transition: the new
                // AVPlayerItem is not yet ready and player.currentTime() may return 0
                // or a stale value. currentTime is restored by qualityItemDidBecomeReady.
                guard !self.isQualityChangePending else { return }
                self.currentTime = seconds
                self.checkSponsorSkip(at: seconds)
                self.updateCaptionCue(for: seconds)
                if self.statsForNerdsVisible { self.updateStatsSnapshot() }
                self.keepUpWithLiveIfNeeded(position: seconds)
                self.watchConnectionSpeed()
                if self.isPlaying, self.settings.historyState == .enabled, self.duration > 0 {
                    await self.tracker.checkpointIfDue(position: seconds, duration: self.duration)
                }
            }
        }
    }

    /// Drops every cached stream URL for `videoId` (player responses, HLS variants) so the next
    /// attempt fetches fresh ones.
    func invalidateStreamCaches(for videoId: String) async {
        await preloadCache.invalidatePlayerInfo(for: videoId)
        HLSManifestCache.shared.invalidate(for: videoId)
        forgetVisionOSAnswer()
        session.tvSignInAdaptive = nil
        playerLog.notice("[recovery] invalidated cached stream URLs for \(videoId)")
    }

    /// Reloads `video` after a playback error with fresh stream URLs, resuming
    /// where it stopped instead of from the top (as SmartTube for Android reloads in place).
    func reloadInPlace(video: Video, originalError: Error?) async {
        let isLive = playerInfo?.video.isLive ?? video.isLive
        session.savedPositionToRestore = ReloadPosition.resume(
            current: currentTime, pending: session.savedPositionToRestore, isLive: isLive)
        if let position = session.savedPositionToRestore {
            playerLog.notice("[recovery] reload resumes at \(Int(position))s for \(video.id)")
        }
        // The failed or stalling stream URLs are likely throttled or expired, so the retry
        // must not reuse them from a cache.
        await invalidateStreamCaches(for: video.id)
        await exhaustiveRetry(video: video, originalError: originalError)
    }

    /// Settings > Keep up with live: jumps a lagging live stream back near the live edge.
    private func keepUpWithLiveIfNeeded(position: TimeInterval) {
        guard settings.keepUpWithLive, isPlaying, (playerInfo?.video.isLive ?? currentVideo?.isLive) == true,
            let edge = player.currentItem?.seekableTimeRanges.last?.timeRangeValue.end.seconds
        else { return }
        let since = lastLiveCatchUp.map { Date().timeIntervalSince($0) }
        guard let target = LiveEdgePolicy.catchUpTarget(position: position, liveEdge: edge, sinceLastCatchUp: since)
        else { return }
        lastLiveCatchUp = Date()
        playerLog.notice("[live] \(Int(edge - position))s behind the live edge — jumping to \(Int(target))s")
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    /// While Apple's player owns play/pause, a rate change is the user's play/pause: sync
    /// `isPlaying` and skip stall handling (which would resume a paused video). Returns true
    /// when handled.
    private func followSystemTransport(rate: Float) -> Bool {
        guard transportIsSystemOwned, !isSwappingItem else { return false }
        let playing = rate != 0
        if playing != isPlaying {
            isPlaying = playing
            playerLog.notice("[rateObserver] system player set rate=\(rate) — isPlaying=\(playing)")
            updateNowPlayingPlayback()
        }
        return true
    }

    /// Whether the rate dropping to `newRate` is the player going silent on its own (a stall or
    /// an outside pause) while the app believes it plays.
    func rateDropIsUnexpected(newRate: Float) -> Bool {
        // Ignore rate changes that we ourselves triggered (load/pause/resume/stop)
        // by only acting when the player goes silent unexpectedly while we
        // believed it was playing.
        //
        // Also ignore rate→0 when currentTime is within 1 s of the total
        // duration: that's the video naturally reaching its end, not a stall.
        // In that case AVFoundation will post didPlayToEndTimeNotification
        // immediately after, which calls handlePlaybackEnd() correctly.
        // Without this guard the recovery logic seeks back by ~1 s and fights
        // the natural ending, causing repeated spurious stall reports and
        // blocking the end-of-video / autoplay-next flow (seen in the logs:
        // stall #1–4 at t=15s for a 15.3 s video).
        let nearEnd = duration > 0 && currentTime >= duration - 1.0
        return newRate == 0 && isPlaying && !isSwappingItem && !isHandlingAudioInterruption && !nearEnd
    }

    func setupRateObserver() {
        // KVO on player.rate so isPlaying stays in sync when the system externally
        // pauses the player (e.g. headphones removed, audio session interruption ends
        // without shouldResume). Without this, isPlaying stays true while the player
        // is actually silent, causing handleForeground() to re-start a ghost session.
        rateObserver = player.observe(\.rate, options: [.new]) { [weak self] _, change in
            guard let self, let newRate = change.newValue else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                // A stream that failed mid-play drops the rate to 0 too: that is no pause or stall.
                if newRate == 0, let item = self.player.currentItem, item.status == .failed {
                    self.recoverFromPlaybackFailure(of: item, error: item.error, trigger: "item failed")
                }
                // Apple's speed menu: remember the pick for the channel (never a pause or the
                // app's own rate change).
                self.rememberSpeedPickIfNeeded(rate: newRate)
                if self.followSystemTransport(rate: newRate) { return }
                if self.rateDropIsUnexpected(newRate: newRate) {
                    self.isPlaying = false
                    playerLog.notice("[rateObserver] player.rate→0 while isPlaying=true — syncing isPlaying=false")
                    self.session.stallCount += 1
                    let t = Int(self.currentTime)
                    let stallError = NSError(
                        domain: "SmartTube.PlaybackStall",
                        code: 1,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "player.rate→0 while isPlaying=true at t=\(t)s (stall #\(self.session.stallCount))"
                        ]
                    )
                    playerLog.logError(
                        stallError,
                        context: [
                            "video_id": self.currentVideo?.id ?? "unknown",
                            "stall_at_time": String(t),
                            "stall_count": String(self.session.stallCount),
                            "video_duration": String(Int(self.duration)),
                            "stall_trigger": "rateObserver",
                        ])
                    self.updateNowPlayingPlayback()
                    // Stall recovery: mirror the AVPlayerItemPlaybackStalled path (#193).
                    // Wait (`PlaybackTuning.stallSelfHealWait`) for the system to self-heal
                    // (audio route change, interruption resume, etc.), then nudge the
                    // pipeline if still stalled. Guard on
                    // !isPlaying (already set above) rather than isPlaying, and also on
                    // !isSwappingItem to avoid interfering with intentional item swaps.
                    // Capped at 3 attempts per item, same as the notification-based path.
                    let recoveryCount = self.session.stallCount
                    if recoveryCount <= 3 {
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(for: PlaybackTuning.stallSelfHealWait)
                            guard let self, !self.isPlaying, self.player.rate == 0,
                                !self.isQualityChangePending, !self.isSwappingItem
                            else { return }
                            let seekT = self.currentTime
                            playerLog.notice(
                                "[rateObserver] recovery#\(recoveryCount): seeking to \(seekT)s to flush pipeline")
                            self.player.seek(
                                to: CMTime(seconds: seekT, preferredTimescale: 600),
                                toleranceBefore: .zero,
                                toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600)
                            ) { [weak self] _ in
                                Task { @MainActor [weak self] in
                                    guard let self, !self.isPlaying, self.player.rate == 0 else { return }
                                    self.player.rate = Float(self.effectivePlaybackSpeed)
                                    self.isPlaying = true
                                    playerLog.notice(
                                        "[rateObserver] recovery#\(recoveryCount): rate restored, isPlaying=true")
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
