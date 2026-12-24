import AVFoundation
import MediaPlayer
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - AVPlayer Observers

extension PlaybackViewModel {

    func setupTimeObserver() {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            // An item without a time yet reports NaN, which the `Int(currentTime)` log lines trap on.
            guard time.isNumeric else { return }
            // At once, not in a task: another video may have started by the time that ran.
            MainActor.assumeIsolated { self?.playbackReached(time.seconds) }
        }
    }

    private func playbackReached(_ seconds: Double) {
        if player.timeControlStatus == .playing { playingItem = player.currentItem }
        guard !session.sponsorBlock.isSkippingSegment else { return }
        // Suspend time updates during a quality-change transition: the new
        // AVPlayerItem is not yet ready and player.currentTime() may return 0
        // or a stale value. currentTime is restored by qualityItemDidBecomeReady.
        guard !isQualityChangePending else { return }
        currentTime = seconds
        session.updateEndScreen(at: seconds)
        checkSponsorSkip(at: seconds)
        updateCaptionCue(for: seconds)
        if statsForNerdsVisible { updateStatsSnapshot() }
        keepUpWithLiveIfNeeded(position: seconds)
        watchConnectionSpeed()
        if isPlaying, settings.historyState == .enabled, duration > 0 {
            Task { [tracker, duration] in await tracker.checkpointIfDue(position: seconds, duration: duration) }
        }
    }

    /// Drops every cached stream URL of the load's video (player responses, HLS variants) so the
    /// next attempt fetches fresh ones.
    func invalidateStreamCaches(for load: PlaybackSession) async {
        let videoId = load.video.id
        load.forgetVisionOSAnswer()
        load.forgetSurroundSoundAnswer()
        load.tvSignInAdaptive = nil
        HLSManifestCache.shared.invalidate(for: videoId)
        await preloadCache.invalidatePlayerInfo(for: videoId)
        playerLog.notice("[recovery] invalidated cached stream URLs for \(videoId)")
    }

    /// Reloads the load's video after a playback error with fresh stream URLs, resuming
    /// where it stopped instead of from the top (as SmartTube for Android reloads in place).
    func reloadInPlace(for load: PlaybackSession, trying stages: [LoadStage] = LoadStage.backup) async {
        guard !Task.isCancelled else { return }
        await prepareReload(of: load)
        await tryStages(stages, for: load)
    }

    /// Has the load's next stream start where this one stopped, from fresh addresses.
    private func prepareReload(of load: PlaybackSession) async {
        let isLive = load.playerInfo?.video.isLive ?? load.video.isLive
        load.savedPositionToRestore = ReloadPosition.resume(
            current: load.currentTime, pending: load.savedPositionToRestore, isLive: isLive)
        if let position = load.savedPositionToRestore {
            load.logStep("[recovery] reload resumes at \(Int(position))s for \(load.video.id)")
        }
        // The failed or stalling stream URLs are likely throttled or expired, so the retry
        // must not reuse them from a cache.
        await invalidateStreamCaches(for: load)
    }

    /// Settings > Keep up with live: jumps a lagging live stream back near the live edge, unless
    /// the viewer went back in it.
    private func keepUpWithLiveIfNeeded(position: TimeInterval) {
        guard (playerInfo?.video.isLive ?? currentVideo?.isLive) == true, let item = player.currentItem,
            let edge = item.seekableTimeRanges.last?.timeRangeValue.end.seconds
        else { return }
        if session.liveRewindItem !== item {
            session.liveRewindItem = item
            session.liveRewind.streamChanged()
        }
        session.liveRewind.playbackReached(position, liveEdge: edge)
        guard settings.keepUpWithLive, isPlaying, !session.liveRewind.isActive else { return }
        let since = session.lastLiveCatchUp.map { Date().timeIntervalSince($0) }
        guard let target = LiveEdgePolicy.catchUpTarget(position: position, liveEdge: edge, sinceLastCatchUp: since)
        else { return }
        session.lastLiveCatchUp = Date()
        playerLog.notice("[live] \(Int(edge - position))s behind the live edge — jumping to \(Int(target))s")
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    /// While Apple's player owns play/pause, a rate change is the user's play/pause: sync
    /// `isPlaying` and skip stall handling (which would resume a paused video). Returns true
    /// when handled.
    private func followSystemTransport(rate: Float) -> Bool {
        guard transportIsSystemOwned else { return false }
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
        // Ignore rate to 0 within 1 s of the duration: the natural end posts didPlayToEnd, and recovery would fight it.
        let nearEnd = duration > 0 && currentTime >= duration - 1.0
        return newRate == 0 && isPlaying && !isHandlingAudioInterruption && !nearEnd
    }

    func setupRateObserver() {
        // The stall detection below must know about interruptions (#244), and stop() removes
        // the interruption observer along with this one.
        setupAudioSessionObserver()
        // Without this isPlaying stays true after a system pause and handleForeground() restarts a ghost session.
        rateObserver = player.observe(\.rate, options: [.new]) { [weak self] _, change in
            guard let self, let newRate = change.newValue else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                // A stream that failed mid-play drops the rate to 0 too: that is no pause or stall.
                if newRate == 0, let item = self.failedItem {
                    self.recoverFromPlaybackFailure(of: item, error: item.error, trigger: "item failed")
                }
                // Apple's speed menu: remember the pick for the channel (never a pause or the
                // app's own rate change).
                self.rememberSpeedPickIfNeeded(rate: newRate)
                if self.followSystemTransport(rate: newRate) { return }
                if self.rateDropIsUnexpected(newRate: newRate) {
                    self.isPlaying = false
                    self.logStep("[rateObserver] player.rate→0 while isPlaying=true — syncing isPlaying=false")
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
                    // Mirrors the AVPlayerItemPlaybackStalled path (#193); max 3 attempts per item.
                    let recoveryCount = self.session.stallCount
                    // The player set aside meanwhile (stop, suspend: a new observer or none), another
                    // load or item: its pause is no stall to recover from.
                    let observer = self.rateObserver
                    let item = self.player.currentItem
                    let load = self.session
                    if recoveryCount <= 3 {
                        Task { @MainActor [weak self, clock = self.environment.clock] in
                            await clock.sleep(PlaybackTuning.stallSelfHealWait)
                            guard let self, !self.isPlaying, self.player.rate == 0,
                                !self.isQualityChangePending, self.rateObserver === observer,
                                self.player.currentItem === item, !load.hasEnded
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
                                    guard let self, !self.isPlaying, self.player.rate == 0,
                                        self.rateObserver === observer
                                    else { return }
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
