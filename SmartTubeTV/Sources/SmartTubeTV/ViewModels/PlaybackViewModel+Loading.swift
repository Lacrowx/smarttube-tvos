import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Load Video Lifecycle

extension PlaybackViewModel {

    /// Plays `video`. The video it replaces goes into the history Previous Video goes back
    /// through, unless `addingCurrentToHistory` is false (Previous Video itself).
    public func load(video: Video, addingCurrentToHistory: Bool = true) {
        playerLog.notice(
            "[load] load() called — id=\(video.id) currentVideo=\(self.currentVideo?.id ?? "nil") isLoading=\(self.isLoading) player.item=\(self.player.currentItem != nil)"
        )
        playerLog.notice("[benchmark] load started — videoId=\(video.id) title=\(video.title)")
        if currentVideo?.id == video.id, !isLoading {
            playerLog.notice("[load] re-opening same video \(video.id) — stop() may have deactivated AVAudioSession")
        } else if let prev = currentVideo, prev.id != video.id, !isLoading {
            playerLog.notice("[load] switching from \(prev.id) to \(video.id) after stop()")
        }
        // If the exact same video is already being loaded, ignore the duplicate call.
        // SwiftUI can trigger load() multiple times during a single navigation (e.g.
        // selectedVideo binding re-evaluated while a queue autoplay is in flight).
        // Each duplicate would spawn its own loadAsync and its own burst of log lines.
        if currentVideo?.id == video.id, isLoading {
            playerLog.notice("[load] already loading \(video.id) — ignoring duplicate call")
            return
        }
        playerLog.notice("[load] active video \(video.id) (\(video.title.prefix(120)))")
        isClosed = false
        // A pick (a related video, Previous) replaces the countdown to the recommendation.
        cancelUpNext()
        loadOriginalTitle(of: video.id)
        loadDeArrowTitle(of: video.id)
        // Cancel the previous load's tasks so we never have two concurrent API fetches for
        // the same (or different) video running at the same time.
        session.cancelTasks()
        // The last item's ready, failed and duration handlers must not run for this video.
        itemObserverTask?.cancel()
        itemObserverTask = nil
        durationObserverTask?.cancel()
        durationObserverTask = nil

        // A parked, still-ready item for the same video skips the exhaustiveRetry race.
        if let parked = parkedVideoId,
            parked == video.id,
            let parkedItem = player.currentItem,
            parkedItem.status == .readyToPlay
        {
            playerLog.notice("[fix12] same-video re-open — reusing parked AVPlayerItem for \(video.id)")
            // The parked item plays on, so its session (route, answers) stays, under a new
            // generation: tasks still running for the last load must not write this one's state.
            session.generation &+= 1
            session.restartClock()
            parkedVideoId = nil
            currentVideo = video
            isLoading = false
            isPlaying = false
            videoEnded = false
            error = nil
            wasPlayingBeforeSuspend = false
            // Re-wire the observers stop() removed (end of playback among them) and the stall
            // observer on the still-alive item.
            setupRateObserver()
            setupPlaybackFailureObservers()
            observeStalls(of: parkedItem)
            do {
                try AVAudioSession.sharedInstance().setActive(true)
            } catch {
                playerLog.error("[fix12] AVAudioSession setActive failed: \(error.localizedDescription)")
            }
            setupRemoteCommandCenter()
            player.rate = Float(effectivePlaybackSpeed)
            isPlaying = true
            return
        }
        // The last load's VisionOS request ends with it.
        forgetVisionOSAnswer()
        session = PlaybackSession(generation: session.generation &+ 1)
        // Different video or parked item expired — clear parked state and tear down old item.
        if parkedVideoId != nil {
            player.replaceCurrentItem(with: nil)
            parkedVideoId = nil
        }

        // Report watchtime for the video being replaced before tearing it down.
        // This is the only opportunity when switching via load() directly (e.g. autoplay),
        // since stop()/suspend() are not called in that path.
        if settings.historyState == .enabled, duration > 0 {
            let pos = self.currentTime
            let dur = self.duration
            let flush = tracker.transition(
                to: video.id, cpn: InnerTubeAPI.generateCPN(),
                flushPosition: pos, flushDuration: dur)
            Task { await flush() }
        } else {
            tracker.transition(
                to: video.id, cpn: InnerTubeAPI.generateCPN(),
                flushPosition: 0, flushDuration: 0)
        }

        // #150: on-device history, kept alongside the account reporting (which YouTube
        // doesn't always credit for device-code sign-in).
        if settings.historyState == .enabled {
            LocalWatchHistoryStore.shared.record(video)
        }

        // Stop and clear the current item immediately so the previous frame
        // is not visible while the next video is loading.
        player.pause()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
        videoEnded = false
        wasPlayingBeforeSuspend = false
        currentTime = 0
        duration = 0
        error = nil
        playerInfo = nil
        publishedAt = nil
        nextTitle = nil
        nextDescription = nil
        // The last video's vote and like count go now, not when this one's arrive.
        likeDislike.setLikeStatus(.none)
        likeDislike.beginCounts(youTubeLikes: nil)
        controlsVisible = false
        controlsTimer?.cancel()
        chapters = []
        // Next, shuffle and Related must not use the last video's list while this one loads,
        // nor after its load fails; a queue with a next item turns Next back on below.
        relatedVideos = []
        hasNext = false
        sponsorBlockManager.reset()
        captionsManager.reset()
        audioManager.reset()
        endCards = []

        // A reload of the same video is no step back.
        if addingCurrentToHistory, let prev = currentVideo, prev.id != video.id {
            history.append(prev)
        }
        currentVideo = video
        // Lets checkWrongVideoOnFirstPlay() detect a stale task swapping currentVideo before readyToPlay.
        intendedVideoId = video.id
        intendedVideoTitle = video.title
        pendingWrongVideoCheck = true
        hasPrevious = !history.isEmpty
        qualityManager.reset()
        isQualityChangePending = false
        av1PlaylistLoader = nil
        webMRemuxServer?.stop()
        webMRemuxServer = nil
        AVAssetTrackCache.shared.clear()

        // Show the loading spinner synchronously — set before the Task starts so the
        // first frame of PlayerView already has isLoading=true. Without this, there is a
        // one-frame gap (one run-loop cycle) where the PlayerView renders with isLoading=false,
        // making the spinner invisible until the Task runs and sets it inside loadAsync().
        isLoading = true
        session.loadTask = task(forLoad: session.generation) { await self.loadAsync(video: video) }

        // Prefetch now so the whole video duration is warm-up time.
        let queueIndex = video.playlistId == CurrentQueueStore.playlistID ? video.playlistIndex : nil
        Task { await CurrentQueueStore.shared.setPlayingIndex(queueIndex, videoId: video.id) }
        if let nextIndex = queueIndex.map({ $0 + 1 }) {
            prefetchQueueVideo(at: nextIndex)
            hasNext = true
        }
    }

    func loadAsync(video: Video) async {
        // Re-establish rateObserver: suspend() invalidates it and load() may run without resume().
        setupRateObserver()
        setupPlaybackFailureObservers()
        isLoading = true
        // isLoading = false is set in the .readyToPlay observer so the spinner stays until the first frame is ready
        // (#53).
        playerLog.notice(
            "[loadAsync] start id=\(video.id) title=\(video.title) player.rate=\(self.player.rate) timeControlStatus=\(self.player.timeControlStatus.rawValue)"
        )
        startTVCodecInfoFetch(videoId: video.id)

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

        do {
            // Check VideoPreloadCache for all data types. Fresh hits skip the network
            // call entirely; partial hits fill only the missing pieces in parallel.
            let cached = await preloadCache.consume(videoId: video.id)
            guard isCurrentLoad(video) else { return }
            // Phase 2 uses it whichever route ends up playing.
            session.prefetched = (video.id, cached)
            // Log the full cache verdict as a single line so wrong-video / prefetch-race
            // scenarios are immediately visible in the device log.
            let cacheVerdict =
                "playerInfo=\(cached.playerInfo != nil) nextInfo=\(cached.nextInfo != nil) sponsor=\(cached.sponsorSegments != nil) endCards=\(cached.endCards != nil) tracking=\(cached.trackingURLs != nil) complete=\(cached.isComplete)"
            if cached.playerInfo != nil {
                playerLog.notice("PREFETCH_HIT: \(video.id) — \(cacheVerdict)")
            } else {
                playerLog.notice("PREFETCH_MISS: \(video.id) — \(cacheVerdict)")
            }
            self.session.cacheStatusSummary = "pi:\(cached.playerInfo != nil ? "HIT" : "MISS")"

            // Applied before Phase 2 so the player screen shows the override at once.
            if settings.deArrowEnabled, let deArrow = cached.deArrowBranding {
                currentVideo?.deArrowTitle = deArrow.title
                currentVideo?.deArrowThumbnailTimestamp = deArrow.thumbnailTimestamp
            }

            // cached.trackingURLs is .some(nil) when the prefetch kept none; treat that as a miss.
            let cachedTrackingURLs: PlaybackTrackingURLs? = cached.trackingURLs.flatMap { $0 }
            let authTrackingTask = await startTrackingURLs(videoId: video.id, cached: cachedTrackingURLs)

            let info: PlayerInfo
            // The iOS answer had no URLs and `info` is VisionOS's; its HLS stream needs the
            // VisionOS handling (codec filter, user agent), not the regular path below.
            var isVisionOSInfo = false
            if let cachedInfo = cached.playerInfo {
                playerLog.notice(
                    "PREFETCH_HIT: playerInfo for \(video.id) — skipping network (hls=\(cachedInfo.hlsURL != nil) dash=\(cachedInfo.dashURL != nil) formats=\(cachedInfo.formats.count))"
                )
                info = cachedInfo
            } else if let inFlight = await preloadCache.inFlightPlayerFetch(videoId: video.id),
                let coalescedInfo = await inFlight.value
            {
                playerLog.notice("PREFETCH_COALESCE: playerInfo for \(video.id) — joined in-flight prefetch task")
                info = coalescedInfo
            } else {
                do {
                    if Self.forcesBotCheck { throw APIError.ipBlocked("simulated for testing") }
                    (info, isVisionOSInfo) = try await api.fetchPlayerInfo(
                        videoId: video.id, withoutURLs: { await self.visionOSInfo(videoId: video.id) })
                } catch {
                    if case APIError.ipBlocked(let reason) = error {
                        // An IP block: every extra /player call can extend it, so no retries; try the TV
                        // sign-in, else report the block.
                        playerLog.error("⚠️ iOS client detected IP block — reason: \(reason)")
                        // Feed prefetches would keep asking from the same blocked network,
                        // and the parallel tracking request has not reached /player yet.
                        authTrackingTask?.cancel()
                        await preloadCache.pauseForNetworkBlock()
                        // The TV sign-in still gets adaptive formats (see fetchPlayerInfoTVSamsungSignedIn);
                        // that is the only way to play. Else report the block.
                        let signedInInfo = await adaptivePlayerInfoWithTVSignIn(videoId: video.id)
                        // `session` is the next video's once another load came meanwhile.
                        guard isCurrentLoad(video) else { return }
                        guard let signedInInfo else { throw error }
                        session.blockedWithoutHLS = true
                        info = signedInInfo
                    } else {
                        throw error
                    }
                }
                // A TV sign-in stream after a block needs this load's solved n; don't cache it for
                // prefetch. Nor a VisionOS one: a cached answer is played as an iOS one.
                if !session.blockedWithoutHLS, !isVisionOSInfo {
                    await preloadCache.store(playerInfo: info, for: video.id)
                }
            }
            // Discard the result if the user navigated away while awaiting.
            guard isCurrentLoad(video) else {
                playerLog.notice("[loadAsync] superseded: discarding playerInfo for \(video.id)")
                return
            }
            playerInfo = info
            session.iOSAnswered = !isVisionOSInfo && !session.blockedWithoutHLS
            availableFormats = PlaybackQualityManager.deduplicatedVideoFormats(info.formats)
            playerLog.notice(
                "[loadAsync] availableFormats after initial dedup: raw=\(info.formats.count) deduped=\(availableFormats.count) maxH=\(availableFormats.map(\.height).max() ?? 0)"
            )
            availableCaptions = info.captionTracks
            autoApplyCaptionPreference(tracks: info.captionTracks)
            selectedFormat = nil

            playerLog.notice(
                "playerInfo: formats=\(info.formats.count) hlsURL=\(info.hlsURL?.logDescription ?? "nil") dashURL=\(info.dashURL?.logDescription ?? "nil")"
            )
            for (i, fmt) in info.formats.enumerated() {
                playerLog.notice(
                    "  format[\(i)] mimeType=\(fmt.mimeType) quality=\(fmt.label) url=\(fmt.url?.logDescription ?? "nil")"
                )
            }

            let prefURL = info.preferredStreamURL
            playerLog.notice("preferredStreamURL=\(prefURL?.logDescription ?? "nil")")

            // --- SponsorBlock ---
            // Segments from the cache are applied inline (fast path, zero network cost).
            // Stale segments are applied immediately and revalidated in Phase 2.
            // When not cached, the fetch is deferred to Phase 2 (runs concurrently with
            // AVPlayer buffering) so it does not block the spinner.
            sponsorSegments = []
            let channelIsExcluded =
                video.channelId.map {
                    settings.sponsorBlockExcludedChannels.keys.contains($0)
                } ?? false
            playerLog.notice(
                "[sponsorBlock] enabled=\(settings.sponsorBlockEnabled) channelExcluded=\(channelIsExcluded) categories=\(settings.activeSponsorCategories.count)"
            )
            if settings.sponsorBlockEnabled, !channelIsExcluded {
                if let cachedSegments = cached.sponsorSegments {
                    // Cache hit (fresh or stale) — apply immediately.
                    let isStaleSponsor = cached.staleFields.contains(.sponsorSegments)
                    let minDur = settings.sponsorBlockMinSegmentDuration
                    let filtered =
                        minDur > 0
                        ? cachedSegments.filter { ($0.end - $0.start) >= minDur }
                        : cachedSegments
                    sponsorSegments = filtered
                    let sbCacheLabel = isStaleSponsor ? "STALE" : "HIT"
                    playerLog.notice(
                        "[sponsorBlock] cache \(sbCacheLabel): \(cachedSegments.count) raw -> \(filtered.count) applied"
                    )
                } else {
                    playerLog.notice("[sponsorBlock] cache MISS — will fetch in phase2")
                }
                // Full miss or stale: Phase 2 will fetch or revalidate.
            } else {
                playerLog.notice("[sponsorBlock] skipped (disabled or channel excluded)")
            }

            let savedState = await VideoStateStore.shared.state(for: video.id)
            guard isCurrentLoad(video) else { return }
            if savedState != nil, video.isFinishedRemotely {
                // Finished on another device: the local position is stale, start from the top.
                await VideoStateStore.shared.clear(videoId: video.id)
                playerLog.notice("Not restoring position for \(video.id): finished on another device")
            } else if let pos = savedState?.position, pos > 5 {
                session.savedPositionToRestore = pos
                playerLog.notice("Restoring position \(Int(pos))s for \(video.id)")
            }
            // Filter the picker to heights the HLS manifest offers; fetched in the background, off the critical path.
            if let hlsURL = info.hlsURL, !isVisionOSInfo {
                _ = loadBoundTask { [weak self] in
                    let variantURLs = await self?.fetchHLSVariantURLs(url: hlsURL) ?? [:]
                    // A later load, or another route (VP9 and AV1 reach above the HLS stream's
                    // 1080p), may have moved on: these variants are not its quality menu.
                    guard let self, !variantURLs.isEmpty, self.isCurrentLoad(video),
                        self.route.map({ $0.stream == .regular(hls: true) }) ?? true
                    else { return }
                    self.hlsVariantURLs = variantURLs
                    let beforeCount = self.availableFormats.count
                    self.availableFormats = PlaybackQualityManager.hlsQualityOptions(
                        playable: self.availableFormats, response: info.formats, variants: variantURLs)
                    playerLog.notice(
                        "HLS variants (bg): \(variantURLs.keys.sorted().reversed()) — filtered quality picker \(beforeCount) → \(self.availableFormats.count) options"
                    )
                    if let sel = self.selectedFormat, !variantURLs.keys.contains(sel.height) {
                        self.selectedFormat = nil
                    }
                }
            }
            // Settings → video codec (VP9 / AV1): try before the regular path, which caps at 1080p H.264.
            if await tryTVPreferredCodecPlayback(video: video) { return }
            guard isCurrentLoad(video) else { return }
            if isVisionOSInfo {
                // H.264 setting, or nothing above 1080p: exhaustiveRetry starts with VisionOS's H.264 stream.
                await exhaustiveRetry(video: video, originalError: nil)
                return
            }
            // Build player item — preferredStreamURL is guaranteed non-nil here because
            // parsePlayerInfo throws APIError.unavailable when streamingData is absent.
            guard let masterStreamURL = info.preferredStreamURL else {
                // iOS client returned adaptive-only formats (no HLS, no muxed stream).
                // Try adaptive composition first — iOS adaptive streams (c=IOS) may be rqh=0.
                // attemptComposition has a rqh=1 guard and returns false immediately if blocked;
                // in that case (or if AVPlayer 403s) we fall through to exhaustiveRetry.
                if !info.formats.isEmpty {
                    playerLog.notice("⚠️ adaptive-only iOS response — trying adaptive composition (c=IOS may be rqh=0)")
                    let attempt = StreamAttempt(.iOS, .firstChoice)
                    if await tryAllStreams(video: video, info: info, attempt: attempt, skipMuxed: true) { return }
                    playerLog.notice("⚠️ iOS adaptive composition failed — retrying exhaustively")
                    await exhaustiveRetry(video: video, originalError: nil)
                    return
                }
                playerLog.error("❌ No stream URL after successful parse (should not happen)")
                throw APIError.decodingError("No stream URL")
            }
            // Muxed-only (360p) answers go through exhaustiveRetry so AndroidVR adaptive is tried before settling.
            if info.hlsURL == nil {
                playerLog.notice(
                    "⚠️ iOS response: no HLS — routing to exhaustiveRetry for adaptive quality before muxed fallback")
                await exhaustiveRetry(video: video, originalError: nil)
                return
            }
            await startRegularStream(video: video, info: info, streamURL: masterStreamURL)
        } catch {
            // A load replaced or stopped meanwhile leaves the spinner and error to the next one.
            guard isCurrentLoad(video) else { return }
            isLoading = false
            // Ignore CancellationError — it is expected when stop() or a new load()
            // cancels an in-flight loadTask. Surfacing it would show a spurious error
            // banner on the next video open.
            guard !(error is CancellationError) else { return }
            playerLog.error("❌ loadAsync error: \(String(describing: error))")
            // signInRequired from the primary iOS client can be a false-positive when
            // the user's auth session is broken (Multilogin INVALID_TOKENS): YouTube
            // returns LOGIN_REQUIRED even for public content. Route to exhaustiveRetry
            // so the fallback clients can try without
            // the broken auth token. Only applies when signed-in — unsigned users
            // hitting truly age-restricted content get the error immediately.
            //
            // httpError(403) is the same class of failure:
            // a stale/expired auth token causes YouTube to return a raw HTTP 403 (no JSON
            // body) instead of a LOGIN_REQUIRED playabilityStatus. Since signInRequired
            // detection requires a parseable body, these arrive here as httpError(403).
            // Route them to exhaustiveRetry too — unauthenticated fallback clients may
            // succeed without the broken token.
            let shouldRetryWithFallback: Bool
            if let apiErr = error as? APIError {
                switch apiErr {
                case .signInRequired:
                    shouldRetryWithFallback = hasAuthToken
                case .httpError(403):
                    shouldRetryWithFallback = hasAuthToken
                // iOS sent no stream URLs and VisionOS failed as well; the other clients may still play.
                case .unavailable where apiErr.isMissingStreamURLs:
                    shouldRetryWithFallback = true
                default:
                    shouldRetryWithFallback = false
                }
            } else {
                shouldRetryWithFallback = false
            }
            if shouldRetryWithFallback {
                playerLog.notice(
                    "⚠️ \(error.localizedDescription) from primary client — routing to exhaustiveRetry for fallback clients"
                )
                session.exhaustiveRetryTask?.cancel()
                session.exhaustiveRetryTask = loadBoundTask { [weak self] in
                    await self?.exhaustiveRetry(video: video, originalError: error)
                }
            } else {
                self.error = error
            }
        }
    }

    // MARK: - Cleanup

    public func stop() {
        playerLog.notice(
            "[stop] stop() called — currentVideo=\(self.currentVideo?.id ?? "nil") currentTime=\(Int(self.currentTime))s isLoading=\(self.isLoading)"
        )
        if settings.historyState == .enabled, duration > 0 {
            let pos = self.currentTime
            let dur = self.duration
            Task {
                await self.tracker.checkpoint(position: pos, duration: dur)
                playerLog.notice("Saved position \(Int(pos))s for stop")
            }
        }
        player.pause()
        // Keep the parked item so a same-video re-open can reuse it; load() clears it for another video.
        parkedVideoId = currentVideo?.id
        isPlaying = false
        resumesInForeground = false
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            playerLog.error("AVAudioSession deactivation failed: \(error.localizedDescription)")
        }
        // The load, its retries (a stale exhaustiveRetry must not call replaceCurrentItem after stop() returns),
        // the upgrade, Phase 2 and the prefetch.
        session.cancelTasks()
        cancelUpNext()
        // A quality switch under way: its new item's handlers would restart playback or a reload.
        qualityManager.cancel()
        isQualityChangePending = false
        // Reset isLoading immediately so a same-video re-open via play() does not hit
        // the early-return guard in load() before the cancelled task cleans up.
        isLoading = false
        AVAssetTrackCache.shared.clear()
        itemObserverTask?.cancel()
        itemObserverTask = nil
        endObserverTask?.cancel()
        endObserverTask = nil
        stallObserverTask?.cancel()
        stallObserverTask = nil
        durationObserverTask?.cancel()
        durationObserverTask = nil
        // Defense in depth: a live rateObserver could start a retry after stop(); it is re-established in loadAsync().
        rateObserver?.invalidate()
        rateObserver = nil
        stopPlaybackFailureObservers()
        clearNowPlayingInfo()
        removeOwnRemoteCommandTargets()
        if let obs = audioSessionObserver {
            NotificationCenter.default.removeObserver(obs)
            audioSessionObserver = nil
        }
    }
}
