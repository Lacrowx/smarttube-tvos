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
                    load.sponsorBlock.sponsorSegments = segments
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
            load.fetchedRelatedVideos = nextInfo.relatedVideos.filter { $0.id != load.video.id }
            load.hasNext = !relatedVideos(of: load).isEmpty
        } else {
            let fallbackQuery = load.video.title.isEmpty ? nil : load.video.title
            if let query = fallbackQuery {
                let searched = try? await api.search(query: query)
                guard !Task.isCancelled else { return }
                load.fetchedRelatedVideos =
                    searched?.videos.filter { $0.id != load.video.id }.prefix(InnerTubeClients.maxVideoResults).map {
                        $0
                    } ?? []
                load.hasNext = !relatedVideos(of: load).isEmpty
            }
        }
        // If the related-videos fetch resolved hasNext=false but this is a queue
        // video that still has a subsequent item, restore hasNext=true so the
        // next button stays enabled for queue playback.
        if !load.hasNext,
            load.video.playlistId == CurrentQueueStore.playlistID,
            let idx = load.video.playlistIndex
        {
            let queueHasNext = await CurrentQueueStore.shared.videoAt(index: idx + 1) != nil
            guard !Task.isCancelled else { return }
            load.hasNext = queueHasNext
        }
        if let status = nextInfo?.likeStatus { load.likeDislike.setLikeStatus(status) }
        load.likeDislike.beginCounts(youTubeLikes: nextInfo?.likeCount)
        load.publishedAt = nextInfo?.publishedAt
        load.nextTitle = nextInfo?.title
        load.nextDescription = nextInfo?.description
        load.reportedSubscription = nextInfo?.isSubscribed
        if hasAuthToken {
            Task { [api] in await SubscriptionStateStore.shared.loadListIfNeeded(api: api) }
        }
        if let ch = nextInfo?.chapters, !ch.isEmpty {
            load.chapters = ch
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
            show([], of: load)
        } else if let cachedCards = cached.endCards, !cached.staleFields.contains(.endCards) {
            playerLog.notice("cache HIT: endCards (skipping network)")
            show(cachedCards, of: load)
        } else if let staleCards = cached.endCards, cached.staleFields.contains(.endCards) {
            playerLog.notice("SWR: endCards stale — using cached, revalidating in background")
            show(staleCards, of: load)
            let videoId = load.video.id
            Task(priority: .background) { [weak self, api = self.api, preloadCache = self.preloadCache] in
                guard let fresh = try? await api.fetchEndCards(videoId: videoId) else { return }
                await preloadCache.store(endCards: fresh, for: videoId)
                // The cached list can be outdated or empty: the fresh one is for this video too.
                self?.show(fresh, of: load)
                playerLog.notice("endCards: \(fresh.count) from the watch page (revalidated)")
            }
        } else if !info.endCards.isEmpty {
            show(info.endCards, of: load)
            playerLog.notice("endCards: \(info.endCards.count) from primary response")
            await preloadCache.store(endCards: info.endCards, for: load.video.id)
        } else {
            // The watch page is large: it loads beside the rest of this phase, not before it.
            let videoId = load.video.id
            Task { [weak self, api = self.api, preloadCache = self.preloadCache] in
                do {
                    let webCards = try await api.fetchEndCards(videoId: videoId)
                    await preloadCache.store(endCards: webCards, for: videoId)
                    self?.show(webCards, of: load)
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
            let nextId = relatedVideos(of: load).first?.id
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
