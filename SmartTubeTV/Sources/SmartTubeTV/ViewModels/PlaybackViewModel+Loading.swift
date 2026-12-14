import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Load Video Lifecycle

extension PlaybackViewModel {

    public func load(video: Video) {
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
        // Cancel the previous load's tasks so we never have two concurrent API fetches for
        // the same (or different) video running at the same time.
        session.cancelTasks()

        // fix12: Same-video re-open fast path — if stop() parked the AVPlayerItem and it is
        // still .readyToPlay, bypass the entire exhaustiveRetry race (~1.27s saved per hot
        // cycle). Re-activates AVAudioSession, wires end/stall observers, and resumes.
        // Expected: <0.1s in-app → ~0.5s reported (XCTest polling overhead only).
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
        sponsorSegments = []
        captionsManager.reset()
        audioManager.reset()
        endCards = []

        // Push the currently playing video onto the history stack before switching
        if let prev = currentVideo {
            history.append(prev)
        }
        currentVideo = video
        // fix236: Record the intended video at load() time so checkWrongVideoOnFirstPlay()
        // can detect if a stale task swaps currentVideo before readyToPlay fires.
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
        session.loadTask = loadBoundTask { await self.loadAsync(video: video) }

        // Kick off a background prefetch for the next video in the queue
        // so its PlayerInfo is warm in VideoPreloadCache before it is needed.
        // This fires immediately on load() so the full video duration is
        // available as warm-up time, rather than waiting until playback ends.
        let queueIndex = video.playlistId == CurrentQueueStore.playlistID ? video.playlistIndex : nil
        Task { await CurrentQueueStore.shared.setPlayingIndex(queueIndex, videoId: video.id) }
        if let nextIndex = queueIndex.map({ $0 + 1 }) {
            prefetchQueueVideo(at: nextIndex)
            // The queue has a next item — enable the next button immediately so
            // the user can advance before related videos finish loading.
            hasNext = true
        }
    }

    func loadAsync(video: Video) async {
        // Defensive re-establish: guarantees rateObserver is live for every load,
        // even if this view model instance went through suspend() (which
        // invalidates it) and is now loading a different video directly via
        // load()/loadAsync() rather than resume(). Idempotent — safe to call even
        // when already set up.
        setupRateObserver()
        setupPlaybackFailureObservers()
        isLoading = true
        // Note: isLoading = false is set in the AVPlayerItem .readyToPlay observer so the
        // spinner stays visible until the first frame is actually ready. It was previously
        // cleared after player.rate was set, which dismissed the spinner before buffering
        // completed on slow networks (GitHub issue #53).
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
            // --- Cache-first load ---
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

            // Apply cached DeArrow overrides (community title / thumbnail timestamp).
            // Done immediately after consume() so VideoCardView can show the override
            // as soon as the player screen appears, before Phase 2 completes.
            if settings.deArrowEnabled, let deArrow = cached.deArrowBranding {
                currentVideo?.deArrowTitle = deArrow.title
                currentVideo?.deArrowThumbnailTimestamp = deArrow.thumbnailTimestamp
            }

            // --- Player info (stream URLs + metadata) ---
            // Kick off an authenticated TV-client player request in parallel with the
            // primary iOS player fetch when the cache doesn't already have tracking URLs.
            // cached.trackingURLs is PlaybackTrackingURLs?? — .some(nil) means the prefetch
            // kept none (it never keeps signed-out ones while signed in); treat that as a miss
            // so we still get live URLs.
            let cachedTrackingURLs: PlaybackTrackingURLs? = cached.trackingURLs.flatMap { $0 }
            let authTrackingTask = await startTrackingURLs(videoId: video.id, cached: cachedTrackingURLs)

            // Fetch player info using the iOS client (unauthenticated).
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
                        // NW-6-FIX: IP-block short-circuit. Every extra /player call from a
                        // blocked IP can extend the block duration — skip ALL retries.
                        // Throw immediately so the error banner appears with the specific VPN message and
                        // without a "Try Again" button. Not logged as a player error —
                        // this is a user-side network condition, not an app bug.
                        playerLog.error("⚠️ iOS client detected IP block — reason: \(reason)")
                        // Feed prefetches would keep asking from the same blocked network,
                        // and the parallel tracking request has not reached /player yet.
                        authTrackingTask?.cancel()
                        await preloadCache.pauseForNetworkBlock()
                        // The TV sign-in still gets adaptive formats (see fetchPlayerInfoTVSamsungSignedIn);
                        // that is the only way to play. Else report the block.
                        guard let signedInInfo = await adaptivePlayerInfoWithTVSignIn(videoId: video.id) else {
                            throw error
                        }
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
            // BUG-005 fix: guard against rapid navigation — if the user navigated away while we
            // were awaiting the player info, discard this result rather than overwrite ViewModel state.
            guard isCurrentLoad(video) else {
                playerLog.notice("[loadAsync] superseded: discarding playerInfo for \(video.id)")
                return
            }
            playerInfo = info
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

            // Restore saved watch position (mirrors VideoStateController)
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
            // Filter the quality picker to only heights that the HLS manifest actually
            // offers. The iOS player response lists all adaptive CDN formats at every
            // quality, but the HLS variant playlist may omit qualities the CDN has not
            // encoded for this video. Parsing the manifest prevents the user from
            // selecting a quality tier that AVPlayer's ABR would silently ignore.
            // HLS variant fetch is NOT on the critical path: we use the master URL for
            // initial playback, so AVPlayer does not need variant URLs to show the first
            // frame. Fetch in a background Task and update the quality picker when done.
            if let hlsURL = info.hlsURL, !isVisionOSInfo {
                Task { [weak self] in
                    let variantURLs = await self?.fetchHLSVariantURLs(url: hlsURL) ?? [:]
                    // A later load may have moved on: these variants are not its quality menu.
                    guard let self, !variantURLs.isEmpty, self.isCurrentLoad(video) else { return }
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
            // When the iOS client has no HLS URL (non-embeddable videos return only muxed
            // 360p), playing masterStreamURL directly would settle for 360p without ever
            // trying AndroidVR adaptive (which works for these videos via visitorData).
            // Route through exhaustiveRetry first; it will try all adaptive paths and fall
            // back to muxed 360p as Phase 2 if all adaptive attempts fail.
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
                default:
                    shouldRetryWithFallback = false
                }
            } else {
                shouldRetryWithFallback = false
            }
            if shouldRetryWithFallback {
                playerLog.notice(
                    "⚠️ \(error.localizedDescription) from primary client (signed-in user) — routing to exhaustiveRetry for fallback clients"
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
        // Save watch position before stopping (mirrors VideoStateController)
        if settings.historyState == .enabled, duration > 0 {
            let pos = self.currentTime
            let dur = self.duration
            Task {
                await self.tracker.checkpoint(position: pos, duration: dur)
                playerLog.notice("Saved position \(Int(pos))s for stop")
            }
        }
        player.pause()
        // fix12: Do NOT call player.replaceCurrentItem(with: nil) — keep the AVPlayerItem
        // alive so load() can detect and reuse it if the same video is re-opened within
        // a short window. Saves the ~1.27s exhaustiveRetry race for hot same-video replays.
        // load() calls replaceCurrentItem(nil) when a different video is requested.
        parkedVideoId = currentVideo?.id
        isPlaying = false
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            playerLog.error("AVAudioSession deactivation failed: \(error.localizedDescription)")
        }
        // The load, its retries (fix235: a stale exhaustiveRetry must not call
        // replaceCurrentItem after stop() returns), the upgrade, Phase 2 and the prefetch.
        session.cancelTasks()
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
        // Defense-in-depth, same reasoning as suspend(): a live rateObserver's KVO
        // closure can independently spawn a new exhaustiveRetryTask after this
        // function returns. stop()'s synchronous pause()/isPlaying=false ordering
        // happens to make that unreachable today, but invalidating here removes the
        // dependency on that ordering. Re-established defensively in loadAsync().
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
