import AVFoundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

/// The answer a load plays from.
struct LoadAnswer {
    enum Source {
        /// The regular request, or an answer of it found prefetched.
        case iOS
        /// The iOS answer had no URLs. VisionOS's HLS stream needs its own handling (codec filter,
        /// user agent), not the regular route.
        case visionOS
        /// The network is blocked, and only the TV sign-in gets formats.
        case tvSignIn
        /// No client's stream played, and the TV sign-in got other files.
        case tvSignInAsLastResort
    }

    let info: PlayerInfo
    let source: Source
}

// MARK: - The load: get an answer, apply it, play it

extension PlaybackViewModel {
    func loadAsync(_ load: PlaybackSession) async {
        // Closed or covered by a page before this began.
        guard !Task.isCancelled else { return }
        preparePlayer(for: load)
        // Fresh hits skip the network call entirely; partial hits fill only the missing pieces.
        let cached = await preloadCache.consume(videoId: load.video.id)
        guard !Task.isCancelled else { return }
        note(cached, in: load)
        // cached.trackingURLs is .some(nil) when the prefetch kept none; treat that as a miss.
        await startTrackingURLs(for: load, cached: cached.trackingURLs ?? nil)
        applyCachedSponsorSegments(cached, to: load)
        await restorePosition(of: load)
        let prefetched = await prefetchedAnswer(for: load, cached: cached.playerInfo)
        await tryStages(LoadStage.newVideo, prefetched: prefetched, for: load)
    }

    /// Gets the regular request's answer and plays the best stream there is for it.
    func playRegularAnswer(prefetched: PlayerInfo?, for load: PlaybackSession) async -> StageOutcome {
        startTVCodecInfoFetch(for: load)
        startSurroundSoundFetch(for: load)
        do {
            let answer = try await answer(for: load, prefetched: prefetched)
            guard !Task.isCancelled else {
                playerLog.notice("[loadAsync] superseded: discarding playerInfo for \(load.video.id)")
                return .ends(nil)
            }
            apply(answer, to: load)
            return try await play(answer, for: load)
        } catch {
            return outcome(of: error, for: load)
        }
    }

    /// Readies what the load needs before its answer is there.
    private func preparePlayer(for load: PlaybackSession) {
        // Re-establish rateObserver: suspend() invalidates it and load() may run without resume().
        setupRateObserver()
        setupPlaybackFailureObservers()
        playerLog.notice(
            "[loadAsync] start id=\(load.video.id) title=\(load.video.title) player.rate=\(self.player.rate) timeControlStatus=\(self.player.timeControlStatus.rawValue)"
        )
        load.forgetVisionOSAnswer()
        load.forgetSurroundSoundAnswer()

        // Seed the Now Playing info BEFORE the ~10 s network phase so the title/channel
        // show in Control Center immediately.
        // stop() calls setActive(false) which tears down the MediaRemote XPC connection;
        // re-activating here (rather than waiting until readyToPlay) closes the gap
        // during which PlayerRemoteXPC reports err=-12860/-12785 and the widget is absent.
        setupRemoteCommandCenter()
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            playerLog.notice("[loadAsync] AVAudioSession activated early (Now Playing pre-seed)")
        } catch {
            playerLog.error("[loadAsync] early setActive failed: \(error.localizedDescription)")
        }
        updateNowPlayingInfo()
    }

    /// Keeps what the preload cache held for the load.
    private func note(_ cached: CachedVideoData, in load: PlaybackSession) {
        // Phase 2 uses it whichever route ends up playing.
        load.prefetched = cached
        // A single line, so wrong-video / prefetch-race scenarios are immediately visible in the log.
        let verdict =
            "playerInfo=\(cached.playerInfo != nil) nextInfo=\(cached.nextInfo != nil) sponsor=\(cached.sponsorSegments != nil) endCards=\(cached.endCards != nil) tracking=\(cached.trackingURLs != nil) complete=\(cached.isComplete)"
        load.logStep("cache \(cached.playerInfo == nil ? "miss" : "hit") — \(verdict)")
        load.startLatency.cacheStatus = "pi:\(cached.playerInfo != nil ? "HIT" : "MISS")"
        // Applied before Phase 2 so the player screen shows the override at once.
        if settings.deArrowEnabled, let deArrow = cached.deArrowBranding {
            load.video.deArrowTitle = deArrow.title
            load.video.deArrowThumbnailTimestamp = deArrow.thumbnailTimestamp
        }
    }

    // MARK: - Getting an answer

    /// The prefetched answer, or the one that is being prefetched.
    private func prefetchedAnswer(for load: PlaybackSession, cached: PlayerInfo?) async -> PlayerInfo? {
        if let cached {
            playerLog.notice(
                "PREFETCH_HIT: playerInfo for \(load.video.id) — skipping network (hls=\(cached.hlsURL != nil) dash=\(cached.dashURL != nil) formats=\(cached.formats.count))"
            )
            return cached
        }
        if let inFlight = await preloadCache.inFlightPlayerFetch(videoId: load.video.id),
            let coalesced = await inFlight.value
        {
            playerLog.notice("PREFETCH_COALESCE: playerInfo for \(load.video.id) — joined in-flight prefetch task")
            return coalesced
        }
        return nil
    }

    /// The prefetched answer when it is a regular one, else a new one.
    private func answer(for load: PlaybackSession, prefetched: PlayerInfo?) async throws -> LoadAnswer {
        if let prefetched, prefetched.sabr == nil { return LoadAnswer(info: prefetched, source: .iOS) }
        let answer = try await fetchAnswer(for: load)
        // A TV sign-in stream after a block needs this load's solved n; don't cache it for
        // prefetch. Nor a VisionOS one: a cached answer is played as an iOS one.
        if answer.source == .iOS { await preloadCache.store(playerInfo: answer.info, for: load.video.id) }
        return answer
    }

    private func fetchAnswer(for load: PlaybackSession) async throws -> LoadAnswer {
        do {
            if Self.forcesBotCheck { throw APIError.ipBlocked("simulated for testing") }
            let (info, isVisionOS) = try await api.fetchPlayerInfo(
                videoId: load.video.id, withoutURLs: { await self.visionOSInfo(for: load) })
            await preloadCache.resumeAfterNetworkBlock()
            return LoadAnswer(info: info, source: isVisionOS ? .visionOS : .iOS)
        } catch APIError.ipBlocked(let reason) {
            // An IP block: every extra /player call can extend it, so no retries; try the TV
            // sign-in, else report the block.
            load.logStep("⚠️ iOS client detected IP block — reason: \(reason)", failed: true)
            if !load.sabr.isServedSignedOut { await stopRequestsAfterBlock(of: load) }
            // The TV sign-in still gets adaptive formats (see `PlayerClient.tvSamsung`).
            if let info = await adaptivePlayerInfoWithTVSignIn(for: load) {
                return LoadAnswer(info: info, source: .tvSignIn)
            }
            // The VP9/AV1 paths' request was sent before the block was known, and may have been served.
            if load.tvCodecInfoFetch != nil, case .success(let info) = await visionOSInfo(for: load) {
                return LoadAnswer(info: info, source: .visionOS)
            }
            throw APIError.ipBlocked(reason)
        }
    }

    /// Feed prefetches would keep asking from the same blocked network, and the parallel tracking
    /// request may not have reached /player yet.
    func stopRequestsAfterBlock(of load: PlaybackSession) async {
        load.trackingInputs?.accountBound?.cancel()
        await preloadCache.pauseForNetworkBlock()
    }

    // MARK: - Applying it

    func apply(_ answer: LoadAnswer, to load: PlaybackSession) {
        let info = answer.info
        load.answerSource = answer.source
        load.playerInfo = info
        load.quality.availableFormats = PlaybackQualityManager.deduplicatedVideoFormats(info.formats)
        load.logStep(
            "answer: \(info.formats.count) formats, \(load.quality.availableFormats.count) in the menu, up to \(load.quality.availableFormats.map(\.height).max() ?? 0)p, HLS \(info.hlsURL == nil ? "no" : "yes")"
        )
        offerCaptions(info.captionTracks, in: load)

        playerLog.notice(
            "playerInfo: formats=\(info.formats.count) hlsURL=\(info.hlsURL?.logDescription ?? "nil") dashURL=\(info.dashURL?.logDescription ?? "nil") preferredStreamURL=\(info.preferredStreamURL?.logDescription ?? "nil")"
        )
        for (i, fmt) in info.formats.enumerated() {
            playerLog.notice(
                "  format[\(i)] mimeType=\(fmt.mimeType) quality=\(fmt.label) url=\(fmt.url?.logDescription ?? "nil")"
            )
        }
    }

    /// Applies prefetched SponsorBlock segments at once, also stale ones, which Phase 2 revalidates.
    /// Phase 2 fetches missing ones too, so that the request doesn't hold up the start.
    private func applyCachedSponsorSegments(_ cached: CachedVideoData, to load: PlaybackSession) {
        guard usesSponsorBlock(for: load) else {
            playerLog.notice("[sponsorBlock] skipped (disabled or channel excluded)")
            return
        }
        guard let segments = cached.sponsorSegments else {
            playerLog.notice("[sponsorBlock] cache MISS — will fetch in phase2")
            return
        }
        applySponsorSegments(segments, to: load)
        let age = cached.staleFields.contains(.sponsorSegments) ? "STALE" : "HIT"
        playerLog.notice(
            "[sponsorBlock] cache \(age): \(segments.count) raw -> \(load.sponsorBlock.sponsorSegments.count) applied")
    }

    /// Has the load start where the video was left.
    private func restorePosition(of load: PlaybackSession) async {
        // Loaded again after a page over the player: it goes on where it was.
        guard load.savedPositionToRestore == nil else { return }
        let saved = await VideoStateStore.shared.state(for: load.video.id)
        guard let saved else { return }
        if load.video.isFinishedRemotely {
            // Finished on another device: the local position is stale, start from the top.
            await VideoStateStore.shared.clear(videoId: load.video.id)
            playerLog.notice("Not restoring position for \(load.video.id): finished on another device")
        } else if saved.position > 5 {
            load.savedPositionToRestore = saved.position
            playerLog.notice("Restoring position \(Int(saved.position))s for \(load.video.id)")
        }
    }

    // MARK: - Playing it

    /// Plays the chosen codec's stream, else the answer's own.
    private func play(_ answer: LoadAnswer, for load: PlaybackSession) async throws -> StageOutcome {
        let info = answer.info
        if let playlist = info.hlsURL, answer.source != .visionOS {
            load.run(.menu) { await self.fetchOwnVariants(of: playlist, for: load) }
        }
        // Settings → video codec (VP9 / AV1): try before the regular path, which caps at 1080p H.264.
        if await tryTVPreferredCodecPlayback(for: load) { return .plays }
        guard !Task.isCancelled else { return .ends(nil) }
        // The other clients start with VisionOS's streams, unless the codec setting has just tried them.
        if answer.source == .visionOS { return .goesOn }
        if let playlist = info.hlsURL {
            await startRegularStream(for: load, info: info, playlist: playlist)
            return .plays
        }
        if info.preferredStreamURL != nil {
            load.logStep("⚠️ iOS response: no HLS, only 360p — asking the other clients first")
            return .goesOn
        }
        guard !info.formats.isEmpty else {
            load.logStep("❌ No stream URL after successful parse (should not happen)", failed: true)
            throw APIError.decodingError("No stream URL")
        }
        load.logStep("⚠️ adaptive-only iOS response — trying adaptive composition (c=IOS may be rqh=0)")
        let attempt = StreamAttempt(.iOS, .firstChoice)
        return StageOutcome(plays: await playStreams(of: info, attempt, progressive: false, for: load) == .plays)
    }

    /// Notes the heights of the load's own HLS stream and cuts its menu to them. Runs beside the
    /// start, off the critical path.
    private func fetchOwnVariants(of playlist: URL, for load: PlaybackSession) async {
        let variants = await environment.hlsVariants(of: playlist)
        guard !variants.isEmpty, !Task.isCancelled else { return }
        load.ownVariants = variants
        // Another stream may be in the player meanwhile (VP9 and AV1 reach above this one's 1080p):
        // its menu stays, and `startRegularStream` cuts this one's if it fails.
        guard load.stream.map({ $0.route.stream == .regular(hls: true) }) ?? true else { return }
        cutMenuToOwnStream(of: load)
    }

    /// Keeps the quality menu to the heights the load's own HLS stream has, once they are known.
    func cutMenuToOwnStream(of load: PlaybackSession) {
        let variants = load.ownVariants
        guard !variants.isEmpty, let info = load.playerInfo else { return }
        load.quality.hlsVariantURLs = variants
        let before = load.quality.availableFormats.count
        load.quality.availableFormats = PlaybackQualityManager.hlsQualityOptions(
            playable: load.quality.availableFormats, response: info.formats, variants: variants)
        playerLog.notice(
            "HLS variants (bg): \(variants.keys.sorted().reversed()) — filtered quality picker \(before) → \(load.quality.availableFormats.count) options"
        )
        if let selected = load.quality.selectedFormat, !variants.keys.contains(selected.height) {
            load.quality.selectedFormat = nil
        }
    }

    // MARK: - Failing

    /// Whether another stage may still play the video after the regular request failed.
    private func outcome(of error: any Error, for load: PlaybackSession) -> StageOutcome {
        // Expected when stop() or a new load() cancels a request: no error to show.
        guard !Task.isCancelled, !(error is CancellationError) else { return .ends(nil) }
        load.logStep("❌ loadAsync error: \(String(describing: error))", failed: true)
        if load.sabr.isServedSignedOut { return .goesOn }
        if case APIError.ipBlocked = error { return .blocked(error) }
        return otherClientsMayPlay(after: error) ? .goesOn : .ends(error)
    }

    private func otherClientsMayPlay(after error: any Error) -> Bool {
        guard let error = error as? APIError else { return false }
        return switch error {
        // With a broken sign-in (INVALID_TOKENS) YouTube asks to sign in even for public videos, or
        // answers 403 without a body; the other clients ask without the token. Signed out, the
        // video is really age-restricted.
        case .signInRequired, .httpError(403): hasAuthToken
        // iOS sent no stream URLs and VisionOS failed as well; the other clients may still play.
        case .unavailable: error.isMissingStreamURLs
        default: false
        }
    }
}
