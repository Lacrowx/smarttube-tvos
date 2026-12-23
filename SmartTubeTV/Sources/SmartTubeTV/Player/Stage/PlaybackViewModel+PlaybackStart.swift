import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - One start step for every route
//
// The regular HLS path, the fallback cascade (HLS, composition, muxed file) and the VP9/AV1/WebM
// routes all end here once their item is the player's, so audio-only mode, stall handling,
// the playback rate and the second loading phase are the same whichever route plays.

extension PlaybackViewModel {
    /// Starts playing `item`, the player's new item for the load from the answer `info` on
    /// `route`: records the route, swaps in the audio-only stream when that mode is on, watches
    /// the playing item for stalls, waits for the TV's mode switch, sets the rate and starts the second loading phase (once per
    /// load, with the data the load found prefetched). False once another load took the player
    /// over meanwhile: the route must then drop what it prepared.
    /// - Parameter resumePosition: where the load resumes, if `item` has already taken that over.
    @discardableResult
    func didStartPlayback(
        _ item: AVPlayerItem, for load: PlaybackSession, info: PlayerInfo, route: PlaybackRoute,
        resumingAt resumePosition: TimeInterval? = nil
    ) async -> Bool {
        load.route = route
        load.logStep("playing through \(route)")
        // Audio-only mode: replaces `item` with the audio stream; keeps it on any failure. The
        // audio starts where the load resumes: the saved position, else where `item` already is.
        load.isStarting = true
        await loadAudioOnlyItemIfEnabled(
            for: load, seekTo: resumePosition ?? load.savedPositionToRestore ?? load.currentTime)
        if !load.startsPaused { await displaySwitchEnds(for: load) }
        load.isStarting = false
        // The audio stream took the position over; `item`, now replaced, never applies it.
        if load.route?.audioOnly == true { load.savedPositionToRestore = nil }
        // Stopped meanwhile, `item` stays parked for a re-open and keeps its route's helpers.
        guard load.isCurrent else { return player.currentItem === item }
        observeStalls(of: player.currentItem ?? item, for: load)
        syncDefaultRateWithEffectiveSpeed()
        if load.startsPaused {
            load.startsPaused = false
            load.isPlaying = false
        } else {
            player.rate = Float(effectivePlaybackSpeed)
            load.isPlaying = true
        }
        playingItem = player.currentItem
        updateNowPlayingInfo()
        // Only reschedule the auto-hide timer when controls are already visible: an
        // unconditional call would cancel a timer a tap during loading started.
        if controlsVisible { scheduleControlsHide() }
        launchPhase2(for: load, info: info)
        noteBlockLosses(of: load)
        recoverFromFailureBeforeStart()
        return true
    }

    /// Watches `item` for playback stalls (#193), counting them per item: logs each one and,
    /// when the player is still silent after `PlaybackTuning.stallSelfHealWait`, nudges it with
    /// a seek to the current position, up to three times per item.
    func observeStalls(of item: AVPlayerItem, for load: PlaybackSession) {
        load.stallCount = 0
        // Registered now, so a stall right after the start isn't missed.
        let stalls = NotificationCenter.default.notifications(
            named: AVPlayerItem.playbackStalledNotification, object: item)
        load.run(.stalls) { [weak self, weak item] in
            for await _ in stalls {
                guard let self, let item, !Task.isCancelled, item === self.player.currentItem else { return }
                load.stallCount += 1
                self.logStall(of: load)
                let recovery = load.stallCount
                guard recovery <= 3 else { continue }
                Task { [weak self] in await self?.nudgeAfterStall(item, recovery: recovery) }
            }
        }
    }

    private func logStall(of load: PlaybackSession) {
        let t = Int(load.currentTime)
        load.logStep(
            "[stall] AVPlayerItemPlaybackStalled at t=\(t)s stall#\(load.stallCount) video=\(load.video.id)"
        )
        let stallError = NSError(
            domain: "SmartTube.PlaybackStall", code: 0,
            userInfo: [
                NSLocalizedDescriptionKey: "AVPlayerItemPlaybackStalled at t=\(t)s (stall #\(load.stallCount))"
            ])
        playerLog.logError(
            stallError,
            context: [
                "video_id": load.video.id,
                "stall_at_time": String(t),
                "stall_count": String(load.stallCount),
                "video_duration": String(Int(load.duration)),
                "stall_trigger": "AVPlayerItemPlaybackStalled",
            ])
    }

    /// After a stall: gives AVPlayer time to recover on its own, then, when the drop in rate is
    /// still unexpected (`rateDropIsUnexpected`), flushes the pipeline with a near-zero seek and
    /// restores the rate.
    private func nudgeAfterStall(_ item: AVPlayerItem, recovery: Int) async {
        await environment.clock.sleep(PlaybackTuning.stallSelfHealWait)
        guard !Task.isCancelled, item === player.currentItem, rateDropIsUnexpected(newRate: player.rate),
            !isQualityChangePending
        else { return }
        let seekT = currentTime
        playerLog.notice("[stall] recovery#\(recovery): seeking to \(seekT)s to flush pipeline")
        player.seek(
            to: CMTime(seconds: seekT, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600)
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isPlaying else { return }
                self.player.rate = Float(self.effectivePlaybackSpeed)
                playerLog.notice("[stall] recovery#\(recovery): rate restored")
            }
        }
    }

    // MARK: - Second loading phase

    /// Starts the second loading phase (related videos, end cards, SponsorBlock, tracking URLs)
    /// with the data the load found prefetched. Once per load: a reload or a
    /// quality upgrade of the same video keeps what the first start fetched.
    func launchPhase2(for load: PlaybackSession, info: PlayerInfo) {
        guard !load.startedPhase2 else { return }
        load.startedPhase2 = true
        let cached =
            load.prefetched
            ?? CachedVideoData(
                playerInfo: nil, trackingURLs: nil, nextInfo: nil, endCards: nil, sponsorSegments: nil,
                deArrowBranding: nil, staleFields: [])
        // Fresh cached segments were applied by `loadAsync`; stale ones are revalidated.
        let sponsorCached = cached.sponsorSegments != nil && !cached.staleFields.contains(.sponsorSegments)
        // The tracking URLs the load started for this video: without them Phase 2 would settle
        // for the signed-out response's, which YouTube does not credit.
        let tracking =
            load.trackingInputs
            ?? TrackingInputs(cached: cached.trackingURLs ?? nil, accountBound: nil)
        load.run(.phase2, priority: .utility) { [weak self] in
            await self?.loadAsyncPhase2(
                for: load, cached: cached, info: info, tracking: tracking, sponsorCached: sponsorCached)
        }
    }
}
