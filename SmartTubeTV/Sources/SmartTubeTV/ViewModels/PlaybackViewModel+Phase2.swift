import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

extension PlaybackViewModel {
    // MARK: - Phase 2: Background enrichment

    /// Fetches what AVPlayer doesn't need to start: related videos, end cards, SponsorBlock (on miss),
    /// tracking URLs, next-video prefetch.
    func loadAsyncPhase2(
        for load: PlaybackSession,
        cached: CachedVideoData,
        info: PlayerInfo,
        tracking: TrackingInputs?,
        sponsorCached: Bool
    ) async {
        guard !Task.isCancelled else { return }

        if !sponsorCached, settings.sponsorBlockEnabled {
            let channelIsExcluded =
                load.video.channelId.map {
                    settings.sponsorBlockExcludedChannels.keys.contains($0)
                } ?? false
            if !channelIsExcluded {
                let videoId = load.video.id
                let cats = settings.activeSponsorCategories
                let minDur = settings.sponsorBlockMinSegmentDuration
                if cached.staleFields.contains(.sponsorSegments) {
                    // Stale data was already applied by loadAsync — revalidate silently.
                    Task(priority: .background) { [weak self] in
                        guard let self else { return }
                        let segments = await self.sponsorBlock.fetchSegments(videoId: videoId, categories: cats)
                        await preloadCache.store(sponsorSegments: segments, for: videoId)
                    }
                } else {
                    // Full miss — fetch now and apply.
                    let fetched = await sponsorBlock.fetchSegments(videoId: videoId, categories: cats)
                    await preloadCache.store(sponsorSegments: fetched, for: videoId)
                    guard !Task.isCancelled else { return }
                    let segments = (fetched ?? []).filter { minDur <= 0 || ($0.end - $0.start) >= minDur }
                    sponsorSegments = segments
                    playerLog.notice("[sponsorBlock] phase2 applied \(segments.count) segments for \(videoId)")
                }
            }
        }

        guard !Task.isCancelled else { return }

        // Full miss blocks so relatedVideos is filled before the panel opens.
        let nextInfo: NextInfo?
        if let cachedNext = cached.nextInfo, !cached.staleFields.contains(.nextInfo) {
            playerLog.notice("cache HIT: nextInfo chapters=\(cachedNext.chapters.count) (skipping network)")
            nextInfo = cachedNext
        } else if let staleNext = cached.nextInfo, cached.staleFields.contains(.nextInfo) {
            playerLog.notice(
                "SWR: nextInfo stale chapters=\(staleNext.chapters.count) — using cached, revalidating in background"
            )
            nextInfo = staleNext
            let videoId = load.video.id
            Task(priority: .background) { [api = self.api, preloadCache = self.preloadCache] in
                if let fresh = try? await api.fetchNextInfo(videoId: videoId) {
                    await preloadCache.store(nextInfo: fresh, for: videoId)
                }
            }
        } else {
            nextInfo = try? await api.fetchNextInfo(videoId: load.video.id)
            if let nextInfo { await preloadCache.store(nextInfo: nextInfo, for: load.video.id) }
        }

        guard !Task.isCancelled else { return }

        if let nextInfo, !nextInfo.relatedVideos.isEmpty {
            relatedVideos = nextInfo.relatedVideos.filter { $0.id != load.video.id }
            hasNext = !relatedVideos.isEmpty
        } else {
            let fallbackQuery = load.video.title.isEmpty ? nil : load.video.title
            if let query = fallbackQuery {
                let searched = try? await api.search(query: query)
                // A later load may have started while the search ran: these aren't its videos.
                guard !Task.isCancelled, currentVideo?.id == load.video.id else { return }
                relatedVideos =
                    searched?.videos.filter { $0.id != load.video.id }.prefix(InnerTubeClients.maxVideoResults).map {
                        $0
                    } ?? []
                hasNext = !relatedVideos.isEmpty
            }
        }
        // If the related-videos fetch resolved hasNext=false but this is a queue
        // video that still has a subsequent item, restore hasNext=true so the
        // next button stays enabled for queue playback.
        if !hasNext,
            load.video.playlistId == CurrentQueueStore.playlistID,
            let idx = load.video.playlistIndex
        {
            let queueHasNext = await CurrentQueueStore.shared.videoAt(index: idx + 1) != nil
            guard !Task.isCancelled, currentVideo?.id == load.video.id else { return }
            hasNext = queueHasNext
        }
        if let status = nextInfo?.likeStatus { likeDislike.setLikeStatus(status) }
        likeDislike.beginCounts(youTubeLikes: nextInfo?.likeCount)
        publishedAt = nextInfo?.publishedAt
        nextTitle = nextInfo?.title
        nextDescription = nextInfo?.description
        reportedSubscription = nextInfo?.isSubscribed.map { (load.video.id, $0) }
        if hasAuthToken {
            Task { [api] in await SubscriptionStateStore.shared.loadListIfNeeded(api: api) }
        }
        if let ch = nextInfo?.chapters, !ch.isEmpty {
            chapters = ch
            playerLog.notice("[chapters] applied \(ch.count) chapters for \(load.video.id)")
        } else {
            playerLog.notice(
                "[chapters] none for \(load.video.id) (nextInfo chapters=\(nextInfo?.chapters.count ?? -1))")
        }

        // hasNext is now fully resolved (related videos + queue fallback). Update the
        // Now Playing info so nextTrackCommand.isEnabled reflects the real
        // state. Without this call the next/prev buttons only appear if hasNext was
        // already true during phase-1 (playlist videos); for home-feed autoplay the
        // buttons are permanently missing.
        updateNowPlayingInfo()

        guard !Task.isCancelled else { return }

        if !settings.endCardsEnabled {
            endCards = []
        } else if let cachedCards = cached.endCards, !cached.staleFields.contains(.endCards) {
            playerLog.notice("cache HIT: endCards (skipping network)")
            endCards = cachedCards
        } else if let staleCards = cached.endCards, cached.staleFields.contains(.endCards) {
            playerLog.notice("SWR: endCards stale — using cached, revalidating in background")
            endCards = staleCards
            let videoId = load.video.id
            Task(priority: .background) { [weak self, api = self.api, preloadCache = self.preloadCache] in
                guard let fresh = try? await api.fetchEndCards(videoId: videoId) else { return }
                await preloadCache.store(endCards: fresh, for: videoId)
                // The cached list can be outdated or empty: the fresh one is for this video too.
                guard let self, self.currentVideo?.id == videoId else { return }
                self.endCards = fresh
                playerLog.notice("endCards: \(fresh.count) from the watch page (revalidated)")
            }
        } else if !info.endCards.isEmpty {
            endCards = info.endCards
            playerLog.notice("endCards: \(info.endCards.count) from primary response")
            await preloadCache.store(endCards: info.endCards, for: load.video.id)
        } else {
            // The watch page is large: it loads beside the rest of this phase, not before it.
            let videoId = load.video.id
            Task { [weak self, api = self.api, preloadCache = self.preloadCache] in
                do {
                    let webCards = try await api.fetchEndCards(videoId: videoId)
                    await preloadCache.store(endCards: webCards, for: videoId)
                    guard let self, self.currentVideo?.id == videoId else { return }
                    self.endCards = webCards
                    playerLog.notice("endCards: \(webCards.count) from the watch page")
                } catch {
                    playerLog.error("endCards fetch failed: \(error.localizedDescription)")
                }
            }
        }

        guard !Task.isCancelled else { return }

        let resolvedTrackingURLs = await trackingURLs(
            cached: tracking?.cached, accountBound: tracking?.accountBound, signedOut: info.trackingURLs,
            videoId: load.video.id)
        guard !Task.isCancelled else { return }
        tracker.setTrackingURLs(resolvedTrackingURLs)

        // Only the video autoplay will play next: none with shuffle or loop, or from a queue.
        let autoplaysFirstRelated = settings.autoplayEnabled && !settings.shuffleEnabled && !settings.loopEnabled
        guard autoplaysFirstRelated, load.video.playlistId != CurrentQueueStore.playlistID,
            let nextId = relatedVideos.first?.id
        else { return }
        let (sponsorCats, deArrowEnabled, token) = (
            settings.activeSponsorCategories, settings.deArrowEnabled, currentAuthToken
        )
        playerLog.notice("[prefetch] scheduling autoplay's next video")
        Task(priority: .background) { [preloadCache] in
            await preloadCache.prefetch(
                videoId: nextId, sponsorCategories: sponsorCats, authToken: token,
                deArrowEnabled: deArrowEnabled, priority: .speculative)
        }

    }
}
