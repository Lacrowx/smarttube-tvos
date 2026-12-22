import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Quality prefetch after a cascade start

extension PlaybackViewModel {
    /// Background pre-warming after a cascade start, alongside the second loading phase.
    func startQualityPrefetch(for load: PlaybackSession, info: PlayerInfo) {
        load.work[.prefetch]?.cancel()
        // SABR's local stream has every quality already.
        guard info.sabr == nil else { return }
        if info.bestAdaptiveAudioURL == nil {
            load.run(.prefetch, priority: .utility) { [weak self] in
                await self?.fetchAndCacheAdaptivePlayerInfo(for: load, muxedInfo: info)
            }
        } else if settings.preferredQuality != .auto {
            load.run(.prefetch, priority: .utility) { [weak self] in
                await self?.prefetchPreferredQualityTracks(for: load, info: info)
            }
        }
    }

    /// Fetches AndroidVR info so the first quality tap skips the 403 recovery cycle.
    private func fetchAndCacheAdaptivePlayerInfo(for load: PlaybackSession, muxedInfo: PlayerInfo) async {
        playerLog.notice("[prefetch] muxed fallback — fetching AndroidVR playerInfo in background")
        do {
            let vrInfo = try await api.fetchPlayerInfo(videoId: load.video.id, client: .androidVR)
            guard !Task.isCancelled else { return }
            guard vrInfo.bestAdaptiveAudioURL != nil else {
                playerLog.notice("[prefetch] AndroidVR returned no adaptive audio — playerInfo not upgraded")
                return
            }
            guard load.playerInfo?.bestAdaptiveAudioURL == nil else {
                playerLog.notice("[prefetch] playerInfo already upgraded or video changed — discarding prefetch result")
                return
            }
            load.playerInfo = vrInfo
            let vrFormats = PlaybackQualityManager.deduplicatedVideoFormats(vrInfo.formats)
            let maxCurrentH = load.quality.availableFormats.map(\.height).max() ?? 0
            let maxVRH = vrFormats.map(\.height).max() ?? 0
            // Only update availableFormats (quality-picker options) when at least one format
            // is rqh-free. rqh=1 formats are immediately reverted by reloadDASHItem's rqh guard
            // and should not appear in the picker.
            let hasRqhFreeFormat = vrFormats.contains { fmt in
                guard let url = fmt.url else { return false }
                return !PlaybackQualityManager.urlHasRqhEnforcement(url)
            }
            if hasRqhFreeFormat && (vrFormats.count > load.quality.availableFormats.count || maxVRH > maxCurrentH) {
                load.quality.availableFormats = vrFormats
            }
            playerLog.notice(
                "⚡ [prefetch] playerInfo upgraded to AndroidVR (\(vrFormats.count) formats) — quality switches skip 403 recovery"
            )
            await prefetchPreferredQualityTracks(for: load, info: vrInfo)
        } catch {
            playerLog.notice("[prefetch] background AndroidVR fetch failed: \(error)")
        }
    }

    /// A cache hit saves the CDN round-trip on the first quality tap.
    private func prefetchPreferredQualityTracks(for load: PlaybackSession, info: PlayerInfo) async {
        guard settings.preferredQuality != .auto,
            let maxH = settings.preferredQuality.maxHeight
        else { return }
        guard
            let videoURL = PlaybackQualityManager.selectBestVideoFormat(
                from: info.formats, preferredMaxHeight: maxH,
                preferH264: settings.prefersH264Formats
            )?.url,
            let audioURL = planConditions(for: load).audio(of: info)?.url
        else { return }
        let files = CompositionFiles(playingAnswersVideo: videoURL, audio: audioURL, through: load.stream?.ipv4Server)
        do {
            try await files.loadTracks(timeout: .seconds(60), cached: true, in: environment)
            playerLog.notice("⚡ [prefetch] tracks cached for \(maxH)p: \(files.logDescription)")
        } catch {
            playerLog.notice("[prefetch] no tracks for \(maxH)p: \(error)")
        }
    }
}
