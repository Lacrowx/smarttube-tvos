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
        if !sponsorCached { await loadSponsorSegments(for: load, cached: cached) }

        guard !Task.isCancelled else { return }
        let nextInfo = await nextInfo(for: load, cached: cached)
        guard !Task.isCancelled else { return }
        await showRelatedVideos(nextInfo?.relatedVideos ?? [], of: load)
        guard !Task.isCancelled else { return }
        apply(nextInfo, to: load)
        // `hasNext` is settled now: without this the Next button only shows when it was already
        // true at the start (playlist videos).
        updateNowPlayingInfo()

        await loadEndCards(for: load, cached: cached, info: info)

        guard !Task.isCancelled else { return }
        let urls = await trackingURLs(
            cached: tracking?.cached, accountBound: tracking?.accountBound, signedOut: info.trackingURLs,
            videoId: load.video.id)
        guard !Task.isCancelled else { return }
        tracker.setTrackingURLs(urls)

        prefetchAutoplayVideo(after: load)
    }

    // MARK: - SponsorBlock

    func usesSponsorBlock(for load: PlaybackSession) -> Bool {
        guard settings.sponsorBlockEnabled else { return false }
        return load.video.channelId.map { settings.sponsorBlockExcludedChannels[$0] == nil } ?? true
    }

    /// Has the player skip `segments`, without those shorter than the setting allows.
    func applySponsorSegments(_ segments: [SponsorSegment], to load: PlaybackSession) {
        let minimum = settings.sponsorBlockMinSegmentDuration
        load.sponsorBlock.sponsorSegments =
            minimum > 0 ? segments.filter { $0.end - $0.start >= minimum } : segments
    }

    private func loadSponsorSegments(for load: PlaybackSession, cached: CachedVideoData) async {
        guard usesSponsorBlock(for: load) else { return }
        let videoId = load.video.id
        let categories = settings.activeSponsorCategories
        if cached.staleFields.contains(.sponsorSegments) {
            // Stale data was already applied by loadAsync — revalidate silently.
            Task(priority: .background) { [sponsorBlock, preloadCache] in
                let segments = await sponsorBlock.fetchSegments(videoId: videoId, categories: categories)
                await preloadCache.store(sponsorSegments: segments, for: videoId)
            }
            return
        }
        let fetched = await sponsorBlock.fetchSegments(videoId: videoId, categories: categories)
        await preloadCache.store(sponsorSegments: fetched, for: videoId)
        guard !Task.isCancelled else { return }
        applySponsorSegments(fetched ?? [], to: load)
        playerLog.notice(
            "[sponsorBlock] phase2 applied \(load.sponsorBlock.sponsorSegments.count) segments for \(videoId)")
    }

    // MARK: - Related videos, likes, chapters

    /// The `/next` response: the cached one, also when stale, else a new one, which this waits for so
    /// that the related videos are there before the panel opens.
    private func nextInfo(for load: PlaybackSession, cached: CachedVideoData) async -> NextInfo? {
        let videoId = load.video.id
        guard let cachedNext = cached.nextInfo else {
            let fetched = try? await api.fetchNextInfo(videoId: videoId)
            if let fetched { await preloadCache.store(nextInfo: fetched, for: videoId) }
            return fetched
        }
        if cached.staleFields.contains(.nextInfo) {
            playerLog.notice(
                "SWR: nextInfo stale chapters=\(cachedNext.chapters.count) — using cached, revalidating in background")
            Task(priority: .background) { [api, preloadCache] in
                if let fresh = try? await api.fetchNextInfo(videoId: videoId) {
                    await preloadCache.store(nextInfo: fresh, for: videoId)
                }
            }
        } else {
            playerLog.notice("cache HIT: nextInfo chapters=\(cachedNext.chapters.count) (skipping network)")
        }
        return cachedNext
    }

    /// Shows `related`, or what a search for the title finds when there are none, and settles
    /// whether there is a next video.
    private func showRelatedVideos(_ related: [Video], of load: PlaybackSession) async {
        if !related.isEmpty {
            load.fetchedRelatedVideos = related.filter { $0.id != load.video.id }
            load.hasNext = !relatedVideos(of: load).isEmpty
        } else if !load.video.title.isEmpty {
            let found = try? await api.search(query: load.video.title)
            guard !Task.isCancelled else { return }
            let others = (found?.videos ?? []).filter { $0.id != load.video.id }
            load.fetchedRelatedVideos = Array(others.prefix(InnerTubeClients.maxVideoResults))
            load.hasNext = !relatedVideos(of: load).isEmpty
        }
        // The queue goes on even without related videos.
        if !load.hasNext, load.video.playlistId == CurrentQueueStore.playlistID,
            let index = load.video.playlistIndex
        {
            let queueHasNext = await CurrentQueueStore.shared.videoAt(index: index + 1) != nil
            guard !Task.isCancelled else { return }
            load.hasNext = queueHasNext
        }
    }

    private func apply(_ nextInfo: NextInfo?, to load: PlaybackSession) {
        if let status = nextInfo?.likeStatus { load.likeDislike.setLikeStatus(status) }
        load.likeDislike.beginCounts(youTubeLikes: nextInfo?.likeCount)
        load.publishedAt = nextInfo?.publishedAt
        load.nextTitle = nextInfo?.title
        load.nextDescription = nextInfo?.description
        load.reportedSubscription = nextInfo?.isSubscribed
        if hasAuthToken {
            Task { [api] in await SubscriptionStateStore.shared.loadListIfNeeded(api: api) }
        }
        if let chapters = nextInfo?.chapters, !chapters.isEmpty { load.chapters = chapters }
        playerLog.notice("[chapters] \(nextInfo?.chapters.count ?? -1) for \(load.video.id)")
    }

    // MARK: - End cards

    private func loadEndCards(for load: PlaybackSession, cached: CachedVideoData, info: PlayerInfo) async {
        if !settings.endCardsEnabled {
            show([], of: load)
        } else if let cards = cached.endCards {
            show(cards, of: load)
            let isStale = cached.staleFields.contains(.endCards)
            playerLog.notice("endCards: \(cards.count) cached\(isStale ? " (stale, revalidating)" : "")")
            // The cached list can be outdated or empty: the fresh one is for this video too.
            if isStale { fetchEndCards(for: load, priority: .background) }
        } else if !info.endCards.isEmpty {
            show(info.endCards, of: load)
            playerLog.notice("endCards: \(info.endCards.count) from primary response")
            await preloadCache.store(endCards: info.endCards, for: load.video.id)
        } else {
            fetchEndCards(for: load)
        }
    }

    /// Gets the cards from the watch page, which is large: beside the rest of the phase, not before it.
    private func fetchEndCards(for load: PlaybackSession, priority: TaskPriority? = nil) {
        let videoId = load.video.id
        Task(priority: priority) { [weak self, api, preloadCache] in
            do {
                let cards = try await api.fetchEndCards(videoId: videoId)
                await preloadCache.store(endCards: cards, for: videoId)
                self?.show(cards, of: load)
                playerLog.notice("endCards: \(cards.count) from the watch page")
            } catch {
                playerLog.error("endCards fetch failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - The next video

    /// Prefetches the video autoplay will play next: none with shuffle or loop, or from a queue.
    private func prefetchAutoplayVideo(after load: PlaybackSession) {
        guard settings.autoplayEnabled, !settings.shuffleEnabled, !settings.loopEnabled,
            load.video.playlistId != CurrentQueueStore.playlistID,
            let nextId = relatedVideos(of: load).first?.id
        else { return }
        let (categories, deArrowEnabled, token) = (
            settings.activeSponsorCategories, settings.deArrowEnabled, currentAuthToken
        )
        playerLog.notice("[prefetch] scheduling autoplay's next video")
        Task(priority: .background) { [preloadCache] in
            await preloadCache.prefetch(
                videoId: nextId, sponsorCategories: categories, authToken: token,
                deArrowEnabled: deArrowEnabled, priority: .speculative)
        }
    }
}
