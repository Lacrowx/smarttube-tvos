import AVFoundation
import SmartTubeIOSCore
import os

#if canImport(UIKit)
import MediaPlayer
#endif

private let playerLog = CrashlyticsLogger(category: "Player")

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
                // Don't overwrite the slider position or trigger SponsorBlock auto-seeks
                // while the user is scrubbing. Auto-seeks call seek() → showControls() →
                // scheduleControlsHide(), which cancels and restarts the 4 s hide-timer
                // every 0.5 s, preventing controls from ever auto-hiding post-scrub.
                guard !self.isScrubbing else { return }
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

    /// Drops every cached stream URL for `videoId` (player response, HLS variants, WebView HLS
    /// URL) so the next attempt fetches fresh ones.
    func invalidateStreamCaches(for videoId: String) async {
        await VideoPreloadCache.shared.invalidatePlayerInfo(for: videoId)
        await VideoPreloadCache.shared.invalidateWKHLSURL(for: videoId)
        HLSManifestCache.shared.invalidate(for: videoId)
        playerLog.notice("[recovery] invalidated cached stream URLs for \(videoId)")
    }

    /// Reloads `video` after a playback error or a stall loop with fresh stream URLs, resuming
    /// where it stopped instead of from the top (as SmartTube for Android reloads in place).
    func reloadInPlace(video: Video, originalError: Error?) async {
        let isLive = playerInfo?.video.isLive ?? video.isLive
        savedPositionToRestore = ReloadPosition.resume(
            current: currentTime, pending: savedPositionToRestore, isLive: isLive)
        if let position = savedPositionToRestore {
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
            #if canImport(UIKit)
            updateNowPlayingPlayback()
            #endif
        }
        return true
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
                // blocking the end-of-video / autoplay-next flow (crash log confirmed
                // via Crashlytics: stall #1–4 at t=15s for a 15.3 s video).
                let nearEnd = self.duration > 0 && self.currentTime >= self.duration - 1.0
                // A stream that failed mid-play drops the rate to 0 too: that is no pause or stall.
                if newRate == 0, let item = self.player.currentItem, item.status == .failed {
                    self.recoverFromPlaybackFailure(of: item, error: item.error, trigger: "item failed")
                }
                // Apple's speed menu: remember the pick for the channel (never a pause or the
                // app's own rate change).
                self.rememberSpeedPickIfNeeded(rate: newRate)
                if self.followSystemTransport(rate: newRate) { return }
                let playerWentSilent =
                    newRate == 0 && self.isPlaying && !self.isSwappingItem && !self.isHandlingAudioInterruption
                    && !nearEnd
                if playerWentSilent {
                    self.isPlaying = false
                    playerLog.notice("[rateObserver] player.rate→0 while isPlaying=true — syncing isPlaying=false")
                    self.stallCount += 1
                    if self.firstRapidStallTime == nil { self.firstRapidStallTime = Date() }
                    let t = Int(self.currentTime)
                    let stallError = NSError(
                        domain: "SmartTube.PlaybackStall",
                        code: 1,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "player.rate→0 while isPlaying=true at t=\(t)s (stall #\(self.stallCount))"
                        ]
                    )
                    playerLog.recordNonFatal(
                        stallError,
                        userInfo: [
                            "video_id": self.currentVideo?.id ?? "unknown",
                            "stall_at_time": String(t),
                            "stall_count": String(self.stallCount),
                            "video_duration": String(Int(self.duration)),
                            "stall_trigger": "rateObserver",
                        ])
                    #if canImport(UIKit)
                    self.updateNowPlayingPlayback()
                    #endif
                    // Stall recovery: mirror the AVPlayerItemPlaybackStalled path (#193).
                    // Wait 2 s for the system to self-heal (audio route change, interruption
                    // resume, etc.), then nudge the pipeline if still stalled. Guard on
                    // !isPlaying (already set above) rather than isPlaying, and also on
                    // !isSwappingItem to avoid interfering with intentional item swaps.
                    // Capped at 3 attempts per item, same as the notification-based path.
                    let recoveryCount = self.stallCount
                    let elapsed = self.firstRapidStallTime.map { Date().timeIntervalSince($0) } ?? 0
                    let isRapidRepeat = elapsed < 30
                    if recoveryCount >= 3 && isRapidRepeat && self.exhaustiveRetryTask == nil {
                        // Rapid stall loop: seeks are re-stalling immediately because the
                        // format URL is expired or rate-limited (CDN returns the same broken
                        // URL after each seek). Escalate to exhaustiveRetry instead of
                        // another wasted seek. Guard on exhaustiveRetryTask == nil to avoid
                        // launching duplicate retries if further stalls fire during retry.
                        if let video = self.currentVideo {
                            playerLog.notice(
                                "[rateObserver] rapid stall loop — \(recoveryCount) stalls in \(Int(elapsed))s — escalating to exhaustiveRetry"
                            )
                            let loopError = NSError(
                                domain: "SmartTube.PlaybackStall",
                                code: 2,
                                userInfo: [
                                    NSLocalizedDescriptionKey:
                                        "Stall loop \(recoveryCount)× in \(Int(elapsed))s — format unrecoverable, escalating"
                                ]
                            )
                            self.exhaustiveRetryTask = Task {
                                await self.reloadInPlace(video: video, originalError: loopError)
                            }
                        }
                    } else if recoveryCount <= 3 {
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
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

    #if canImport(UIKit)
    func setupAirPlayObserver() {
        airPlayObserver = player.observe(\.isExternalPlaybackActive, options: [.new]) { [weak self] _, change in
            guard let self, let active = change.newValue else { return }
            Task { @MainActor [weak self] in
                self?.isAirPlaying = active
            }
        }
    }
    #endif
}
