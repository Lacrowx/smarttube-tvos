import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Queue, History & Chapter Navigation

extension PlaybackViewModel {

    // MARK: - Next-video prefetch

    /// `.immediate` priority jumps ahead of speculative prefetches; the cache deduplicates repeats.
    func prefetchQueueVideo(at index: Int) {
        let sponsorCats = settings.activeSponsorCategories
        let token = currentAuthToken
        let deArrowEnabled = settings.deArrowEnabled
        Task(priority: .userInitiated) { [preloadCache] in
            guard let next = await CurrentQueueStore.shared.videoAt(index: index) else { return }
            playerLog.notice("[prefetch] next-queue video index=\(index) id=\(next.id)")
            await preloadCache.prefetch(
                videoId: next.id,
                sponsorCategories: sponsorCats,
                authToken: token,
                deArrowEnabled: deArrowEnabled,
                priority: .immediate
            )
        }
    }

    // MARK: - Navigation

    /// Play the next video. Advances through the Current Queue if one is active; otherwise
    /// plays the newest "Play Next" pick, then falls back to the first related (suggestion) video.
    public func playNext() {
        Task { await advanceToNext() }
    }

    /// The work of `playNext()`, awaitable for tests.
    func advanceToNext() async {
        if let idx = currentVideo?.playlistIndex,
            currentVideo?.playlistId == CurrentQueueStore.playlistID
        {
            if let next = await CurrentQueueStore.shared.videoAt(index: idx + 1) {
                playerLog.notice("playNext (queue): index=\(idx + 1) id=\(next.id)")
                prefetchQueueVideo(at: idx + 2)
                AppLogger.logIntendedVideo(id: next.id, title: next.title)
                load(video: next)
            } else {
                playerLog.notice("playNext (queue): exhausted at index=\(idx), clearing")
                await CurrentQueueStore.shared.clear()
                playNextFromSuggestions()
            }
            return
        }
        if await playUpNextPick() { return }
        playNextFromSuggestions()
    }

    /// Plays the newest video picked with "Play Next" while nothing from the queue was playing.
    /// Returns `false` when there is none.
    private func playUpNextPick() async -> Bool {
        guard let next = await CurrentQueueStore.shared.takeUpNext(excluding: currentVideo?.id) else {
            return false
        }
        guard !Task.isCancelled else { return true }
        playerLog.notice("Play Next pick: id=\(next.id)")
        AppLogger.logIntendedVideo(id: next.id, title: next.title)
        load(video: next)
        return true
    }

    private func playNextFromSuggestions() {
        guard let next = relatedVideos.first else { return }
        playerLog.notice("playNext: id=\(next.id)")
        AppLogger.logIntendedVideo(id: next.id, title: next.title)
        load(video: next)
    }

    /// The video left isn't added to the history, so Previous again goes further back.
    public func playPrevious() {
        guard !history.isEmpty else { return }
        let prev = history.removeLast()
        hasPrevious = !history.isEmpty
        playerLog.notice("playPrevious: id=\(prev.id)")
        AppLogger.logIntendedVideo(id: prev.id, title: prev.title)
        load(video: prev, addingCurrentToHistory: false)
    }

    public func skipToNextChapter() {
        guard let next = chapters.first(where: { $0.startTime > currentTime }) else { return }
        seek(to: next.startTime)
        showControls()
    }

    public func handlePlaybackEnd() {
        if settings.loopEnabled {
            player.seek(to: .zero)
            player.rate = Float(effectivePlaybackSpeed)
            return
        }
        // A skipped outro ends the video before its real end does: one countdown.
        guard upNext == nil else { return }
        playbackEndTask?.cancel()
        playbackEndTask = Task { [label = session.label] in
            await LoadGeneration.$current.withValue(label) { await self.advanceAfterPlaybackEnd() }
        }
    }

    /// SponsorBlock skips the rest of the video: it stops where it is and ends as if it had
    /// played out, so the outro doesn't play on under the Up Next card.
    public func skipToPlaybackEnd() {
        if !settings.loopEnabled {
            player.pause()
            isPlaying = false
        }
        handlePlaybackEnd()
    }

    /// What plays when the current video ends (not looping): the next queue video, else the
    /// newest "Play Next" pick, else a recommendation. Awaitable for tests.
    func advanceAfterPlaybackEnd() async {
        if let idx = currentVideo?.playlistIndex,
            currentVideo?.playlistId == CurrentQueueStore.playlistID
        {
            if settings.queueShuffleEnabled {
                let remaining = await CurrentQueueStore.shared.remainingVideos(after: idx)
                // Another video or the channel page took over while the queue answered.
                guard !Task.isCancelled else { return }
                if let pick = remaining.randomElement() {
                    playerLog.notice("Autoplay (queue, shuffle): random id=\(pick.id)")
                    AppLogger.logIntendedVideo(id: pick.id, title: pick.title)
                    load(video: pick)
                } else {
                    playerLog.notice("Autoplay (queue, shuffle): exhausted, falling back to recommendations")
                    await CurrentQueueStore.shared.clear()
                    await autoplayFromRecommendations()
                }
            } else {
                let next = await CurrentQueueStore.shared.videoAt(index: idx + 1)
                guard !Task.isCancelled else { return }
                if let next {
                    playerLog.notice("Autoplay (queue): index=\(idx + 1) id=\(next.id)")
                    prefetchQueueVideo(at: idx + 2)
                    AppLogger.logIntendedVideo(id: next.id, title: next.title)
                    load(video: next)
                } else {
                    playerLog.notice("Autoplay (queue): exhausted, falling back to recommendations")
                    await CurrentQueueStore.shared.clear()
                    await autoplayFromRecommendations()
                }
            }
            return
        }
        if playsPlayNextPickAtEnd, await playUpNextPick() { return }
        await autoplayFromRecommendations()
    }

    /// Falls back to a recommended video when there's no active queue (or the
    /// queue has just been exhausted): shuffles from `relatedVideos` if shuffle
    /// is enabled, otherwise autoplays the first related video after the Up Next
    /// countdown if autoplay is enabled, otherwise marks the video as ended.
    private func autoplayFromRecommendations() async {
        guard !Task.isCancelled else { return }
        if settings.shuffleEnabled, !relatedVideos.isEmpty {
            let pick = relatedVideos[Int.random(in: 0..<relatedVideos.count)]
            playerLog.notice("Shuffle: loading id=\(pick.id)")
            AppLogger.logIntendedVideo(id: pick.id, title: pick.title)
            load(video: pick)
            return
        }
        guard settings.autoplayEnabled, let next = relatedVideos.first else {
            videoEnded = true
            return
        }
        guard await countDownToUpNext(next) else { return }
        playerLog.notice("Autoplay: loading next video id=\(next.id)")
        AppLogger.logIntendedVideo(id: next.id, title: next.title)
        load(video: next)
    }
}
