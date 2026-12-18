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
    /// Starts playing `item`, the player's new item for `video` from the answer `info` on
    /// `route`: records the route, swaps in the audio-only stream when that mode is on, watches
    /// the playing item for stalls, sets the rate and starts the second loading phase (once per
    /// load, with the data the load found prefetched). False once another load took the player
    /// over during the audio-only swap: the route must then drop what it prepared.
    @discardableResult
    func didStartPlayback(_ item: AVPlayerItem, video: Video, info: PlayerInfo, route: PlaybackRoute) async -> Bool {
        self.route = route
        logStep("playing through \(route)")
        // Audio-only mode: replaces `item` with the audio stream; keeps it on any failure. The
        // audio starts where the load resumes: the saved position `item` hasn't applied yet,
        // else where `item` already is.
        await loadAudioOnlyItemIfEnabled(seekTo: session.savedPositionToRestore ?? currentTime)
        // The audio stream took the position over; `item`, now replaced, never applies it.
        if self.route?.audioOnly == true { session.savedPositionToRestore = nil }
        // Stopped meanwhile, `item` stays parked for a re-open and keeps its route's helpers.
        guard isCurrentLoad(video) else { return player.currentItem === item }
        observeStalls(of: player.currentItem ?? item)
        syncDefaultRateWithEffectiveSpeed()
        if session.startsPaused {
            session.startsPaused = false
            isPlaying = false
        } else {
            player.rate = Float(effectivePlaybackSpeed)
            isPlaying = true
        }
        updateNowPlayingInfo()
        // Only reschedule the auto-hide timer when controls are already visible: an
        // unconditional call would cancel a timer a tap during loading started.
        if controlsVisible { scheduleControlsHide() }
        launchPhase2(video: video, info: info)
        return true
    }

    /// Watches `item` for playback stalls (#193), counting them per item: logs each one and,
    /// when the player is still silent after `PlaybackTuning.stallSelfHealWait`, nudges it with
    /// a seek to the current position, up to three times per item.
    func observeStalls(of item: AVPlayerItem) {
        session.stallCount = 0
        stallObserverTask?.cancel()
        // Registered now, so a stall right after the start isn't missed.
        let stalls = NotificationCenter.default.notifications(
            named: AVPlayerItem.playbackStalledNotification, object: item)
        stallObserverTask = Task { [weak self, weak item] in
            for await _ in stalls {
                guard let self, let item, !Task.isCancelled, item === self.player.currentItem else { return }
                self.session.stallCount += 1
                self.logStall()
                let recovery = self.session.stallCount
                guard recovery <= 3 else { continue }
                Task { [weak self] in await self?.nudgeAfterStall(item, recovery: recovery) }
            }
        }
    }

    private func logStall() {
        let t = Int(currentTime)
        logStep(
            "[stall] AVPlayerItemPlaybackStalled at t=\(t)s stall#\(session.stallCount) video=\(currentVideo?.id ?? "unknown")"
        )
        let stallError = NSError(
            domain: "SmartTube.PlaybackStall", code: 0,
            userInfo: [
                NSLocalizedDescriptionKey: "AVPlayerItemPlaybackStalled at t=\(t)s (stall #\(session.stallCount))"
            ])
        playerLog.logError(
            stallError,
            context: [
                "video_id": currentVideo?.id ?? "unknown",
                "stall_at_time": String(t),
                "stall_count": String(session.stallCount),
                "video_duration": String(Int(duration)),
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

    /// The preload-cache data `loadAsync` found for `videoId`; nil for another video.
    func prefetchedData(for videoId: String) -> CachedVideoData? {
        session.prefetched?.videoId == videoId ? session.prefetched?.data : nil
    }

    /// Starts the second loading phase (related videos, end cards, SponsorBlock, tracking URLs)
    /// for `video`, with the data the load found prefetched. Once per load: a reload or a
    /// quality upgrade of the same video keeps what the first start fetched.
    func launchPhase2(video: Video, info: PlayerInfo) {
        guard session.phase2Load?.generation != session.generation || session.phase2Load?.videoId != video.id else {
            return
        }
        session.phase2Load = (session.generation, video.id)
        let cached =
            prefetchedData(for: video.id)
            ?? CachedVideoData(
                playerInfo: nil, trackingURLs: nil, nextInfo: nil, endCards: nil, sponsorSegments: nil,
                deArrowBranding: nil, staleFields: [])
        // Fresh cached segments were applied by `loadAsync`; stale ones are revalidated.
        let sponsorCached = cached.sponsorSegments != nil && !cached.staleFields.contains(.sponsorSegments)
        // The tracking URLs the load started for this video: without them Phase 2 would settle
        // for the signed-out response's, which YouTube does not credit.
        let tracking =
            trackingInputs(for: video.id)
            ?? TrackingInputs(videoId: video.id, cached: cached.trackingURLs ?? nil, accountBound: nil)
        session.phase2Task?.cancel()
        session.phase2Task = Task(priority: .utility) { [weak self] in
            await self?.loadAsyncPhase2(
                video: video, cached: cached, info: info, tracking: tracking, sponsorCached: sponsorCached)
        }
    }
}
