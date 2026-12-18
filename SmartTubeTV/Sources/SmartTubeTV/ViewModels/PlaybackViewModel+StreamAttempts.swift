@preconcurrency import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")
/// One session for every `rqh=1` probe: a session per probe is never freed.
private let rqhProbeSession = URLSession(configuration: .ephemeral)

// MARK: - Stream attempts
//
// Plays one stream of a client's answer (`StreamAttempt`): an HLS playlist or file through
// `attemptURL`, separate video and audio files through `attemptComposition`, or an item a route
// prepared itself through `playPreparedItem`. The cascade that orders them is in
// `PlaybackViewModel+Fallback.swift`.

extension PlaybackViewModel {

    /// `statusStream` finishes after `.readyToPlay`, `.failed` or `PlaybackTuning.itemStatusTimeout`.
    func attemptURL(_ url: URL, for video: Video, info: PlayerInfo, attempt: StreamAttempt) async -> Bool {
        let label = attempt.description
        playerLog.notice("[\(label)]: \(url.logDescription)")

        let isHLSManifest = attempt.isHLS
        let hlsPolicy = HLSPlaybackPolicy.resolve(
            source: attempt.source, isHLS: isHLSManifest,
            allowsVP9: settings.tvVideoCodec != .h264 && HLSPlaybackPolicy.vp9DecoderAvailable,
            allowsHDR: AVPlayer.eligibleForHDRPlayback
        )
        let newFormats = hlsPolicy.menuFormats(from: info.formats)
        // The variant fetch comes before any write, so an attempt whose load was replaced
        // meanwhile leaves the next video's formats, user agent and quality cap alone.
        var fetchedVariants: (variants: [Int: URL], fromCache: Bool)?
        if let hlsURL = info.hlsURL, url == hlsURL {
            fetchedVariants = await hlsVariantURLs(for: hlsURL, videoId: video.id, attempt: attempt, policy: hlsPolicy)
        }
        // A stale exhaustiveRetry (cancelled by load() or stop()) must not swap the
        // AVPlayerItem under a correctly-playing video. No await from here to the swap.
        guard isCurrentLoad(video) else {
            playerLog.notice(
                "⚠️ [\(label)] fix235: task cancelled or video changed (current=\(currentVideo?.id ?? "nil") expected=\(video.id)) — aborting replaceCurrentItem"
            )
            return false
        }
        playerInfo = info
        // Never reduce quality options for adaptive/HLS streams — preserve the richest set seen.
        // Exception: the muxed fallback always resets availableFormats to
        // the muxed-only formats. This prevents stale rqh=1-blocked adaptive formats from
        // appearing in the quality picker when they can never actually play.
        // Also reset for the tvOS VP9 stream: an earlier list's AV1 UHD entries would be
        // dropped by its codec filter below and hide the VP9 1440p/2160p entries.
        let maxCurrentHeight = availableFormats.map(\.height).max() ?? 0
        let maxNewHeight = newFormats.map(\.height).max() ?? 0
        let isMuxedFallback = attempt.method == .muxed
        if isMuxedFallback || hlsPolicy.keepsVP9 || newFormats.count > availableFormats.count
            || maxNewHeight > maxCurrentHeight || availableFormats.isEmpty
        {
            availableFormats = newFormats
        }
        playerLog.notice(
            "[\(label)] availableFormats after dedup: input=\(info.formats.count) output=\(newFormats.count) kept=\(availableFormats.count) maxH=\(availableFormats.map(\.height).max() ?? 0)"
        )
        availableCaptions = info.captionTracks
        autoApplyCaptionPreference(tracks: info.captionTracks)

        var effectiveURL = url
        var applyHLSHints = false
        if let hlsURL = info.hlsURL, let fetchedVariants {
            let (allVariantURLs, variantsFromCache) = fetchedVariants
            let variantURLs =
                hlsPolicy.maximumHeight.map { cap in
                    allVariantURLs.filter { $0.key <= cap }
                } ?? allVariantURLs
            playerLog.notice(
                "[\(label)] HLS: hlsURL=yes variantCount=\(variantURLs.count) effectiveQuality=\(effectiveQuality)")
            if hlsPolicy.allowedVideoCodecs != nil {
                availableFormats = availableFormats.filter { format in
                    hlsPolicy.allowsFormat(height: format.height, mimeType: format.mimeType)
                }
            }
            if !variantURLs.isEmpty {
                hlsVariantURLs = variantURLs
                let playableFormats = availableFormats.filter { variantURLs.keys.contains($0.height) }
                availableFormats = playableFormats
                // Variant playlists play where the master stalls on manifest.googlevideo.com (needs session auth
                // AVPlayer lacks); filtered or cached ones use the master.
                // Per-video pick (when set) takes precedence over the persisted default —
                // a mid-playback 403 recovery must not silently revert the user's choice.
                let preferredMaxH = hlsPolicy.cappedHeight(requested: effectiveQuality.maxHeight)
                let chosen =
                    preferredMaxH
                    .flatMap { h in variantURLs.filter { $0.key <= h }.max(by: { $0.key < $1.key }) }
                    ?? variantURLs.max(by: { $0.key < $1.key })
                if let chosen {
                    if hlsPolicy.filtersMasterManifest || variantsFromCache {
                        effectiveURL = hlsURL
                        playerLog.notice(
                            "[\(label)] HLS: using master filtered to \(hlsPolicy.allowedVideoCodecs ?? []) with \(chosen.key)p cap and audio renditions"
                        )
                    } else {
                        effectiveURL = chosen.value
                        playerLog.notice("[\(label)] HLS: selected variant \(chosen.key)p")
                    }
                }
            } else {
                playerLog.notice("[\(label)] HLS manifest fetch returned 0 variants — using master as-is")
            }
            qualityManager.configureHLSPlayback(
                userAgent: hlsPolicy.userAgent,
                maximumHeight: hlsPolicy.maximumHeight,
                allowedVideoCodecs: hlsPolicy.allowedVideoCodecs
            )
            qualityManager.setSelectedFormatForCurrentPreference()
            applyHLSHints = true
        } else {
            playerLog.notice("[\(label)] non-HLS URL — no EXT-X-MEDIA, audio tracks will be unavailable")
        }

        session.lastAttemptedStreamURL = effectiveURL
        // HLS requests carry Origin and Referer (browser-style headers).
        let hlsUA = hlsPolicy.userAgent
        var hlsHeaders: [String: String] = ["User-Agent": hlsUA]
        if isHLSManifest {
            hlsHeaders["Origin"] = "https://www.youtube.com"
            hlsHeaders["Referer"] = "https://www.youtube.com/"
        }

        let item: AVPlayerItem
        if applyHLSHints {
            // AVFoundation's native HLS sends our UA on manifest and segment requests.
            let uaOpts: [String: Any] = ["AVURLAssetHTTPHeaderFieldsKey": hlsHeaders]
            let asset = qualityManager.makeHLSAsset(url: effectiveURL, options: uaOpts)
            playerLog.notice("[\(label)] HLS via AVURLAsset (native stack) url=\(effectiveURL.lastPathComponent)")
            item = AVPlayerItem(asset: asset)
        } else {
            // Non-HLS (muxed / DASH): direct AVURLAsset with iOS UA headers.
            let uaOpts: [String: Any] = ["AVURLAssetHTTPHeaderFieldsKey": hlsHeaders]
            item = AVPlayerItem(asset: AVURLAsset(url: effectiveURL, options: uaOpts))
        }
        item.audioTimePitchAlgorithm = .spectral
        // Short startup buffer; reset to system default after readyToPlay.
        item.preferredForwardBufferDuration = 0.5
        Task { [weak item] in
            try? await Task.sleep(for: PlaybackTuning.startupBufferResetDelay)
            item?.preferredForwardBufferDuration = 0
        }
        if applyHLSHints {
            if let maxH = hlsPolicy.cappedHeight(requested: effectiveQuality.maxHeight) {
                item.preferredMaximumResolution = CGSize(width: CGFloat(maxH) * 4, height: CGFloat(maxH))
                item.preferredPeakBitRate = peakBitRate(for: maxH)
                playerLog.notice(
                    "[\(label)] HLS ABR hints: maxH=\(maxH)p peakBitRate=\(peakBitRate(for: maxH) / 1_000_000)Mbps (master URL preserved)"
                )
            } else {
                // Auto: remove all constraints so AVPlayer picks the best available variant.
                item.preferredMaximumResolution = .zero
                item.preferredPeakBitRate = 0
                playerLog.notice("[\(label)] HLS ABR hints cleared (Auto quality, unconstrained)")
            }
        }
        player.replaceCurrentItem(with: item)
        itemObserverTask?.cancel()

        for await status in item.statusStream(timeout: PlaybackTuning.itemStatusTimeout) {
            switch status {
            case .readyToPlay:
                guard isCurrentLoad(video) else { return false }
                playerLog.notice("[benchmark] readyToPlay — \(label) — videoId=\(video.id) title=\(video.title)")
                playerLog.notice("✅ [\(label)] readyToPlay")
                itemBecameReady(item)
                session.timeToPlayMs = Int(Date().timeIntervalSince(session.videoLoadStartedAt) * 1000)
                if session.timeToPlayMs > 4_000 {
                    AppLogger.logSlowVideoLoad(
                        videoId: video.id,
                        elapsedMs: session.timeToPlayMs,
                        streamType: label,
                        hasError: false
                    )
                }
                guard
                    await didStartPlayback(
                        item, video: video, info: info, route: PlaybackRoute(.attempt(attempt)))
                else { return false }
                startQualityPrefetch(video: video, info: info)
                return true
            case .failed:
                let err = item.error?.logDescription ?? "nil"
                let nsErr = item.error as? NSError
                let failURL = (nsErr?.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.logDescription
                playerLog.error("❌ [\(label)] AVPlayerItem failed: \(err)")
                HLSManifestCache.shared.invalidate(for: video.id, source: attempt.manifestCacheSource)
                if let failURL {
                    playerLog.error("❌ [\(label)] failing URL: \(failURL)")
                }
                return false
            case .unknown:
                continue
            @unknown default:
                continue
            }
        }
        return false
    }

    func attemptComposition(
        videoURL: URL, audioURL: URL,
        for video: Video, info: PlayerInfo, attempt: StreamAttempt
    ) async -> Bool {
        let label = attempt.description
        let videoItag =
            URLComponents(url: videoURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "itag" })?.value ?? "?"
        let audioItag =
            URLComponents(url: audioURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "itag" })?.value ?? "?"
        let videoRqh = videoURL.absoluteString.contains("rqh=1") || videoURL.absoluteString.contains("/rqh/1")

        // The files are signed for the client that answered: fetch them with its user agent.
        let profile = attempt.profile
        let clientParam = profile.name
        let ua = profile.userAgent

        // Skip every rqh=1 stream except an exempt client's (probed below).
        if videoRqh && !profile.exemptFromRqh {
            playerLog.notice("[\(label)/adaptive] skipping rqh=1 (client=\(clientParam)) — not exempt")
            return false
        }

        playerLog.notice("[\(label)/adaptive] videoItag=\(videoItag) client=\(clientParam) audioItag=\(audioItag)")

        let assetHeaders: [String: String] = ["User-Agent": ua]

        // Range 0-131071 covers the moov atom: the CDN serves small ranges (206) for SABR videos but stalls larger
        // reads; a stall times out at rqhProbeTimeout.
        if videoRqh && profile.exemptFromRqh {
            var probeReq = URLRequest(url: videoURL)
            probeReq.setValue(ua, forHTTPHeaderField: "User-Agent")
            probeReq.setValue("bytes=0-131071", forHTTPHeaderField: "Range")
            probeReq.timeoutInterval = PlaybackTuning.rqhProbeTimeout / .seconds(1)
            if let (_, probeResp) = try? await rqhProbeSession.data(for: probeReq),
                let http = probeResp as? HTTPURLResponse
            {
                if http.statusCode == 403 || http.statusCode == 401 {
                    playerLog.notice(
                        "❌ [\(label)/adaptive] rqh=1 probe: HTTP \(http.statusCode) — CDN enforcing rqh, skipping composition"
                    )
                    return false
                }
                playerLog.notice(
                    "[\(label)/adaptive] rqh=1 probe: HTTP \(http.statusCode) 128KB delivered — moov atom accessible, proceeding"
                )
            } else {
                // A stall predicts a loadTracks failure (moov atom not accessible): bail now.
                playerLog.notice(
                    "⚠️ [\(label)/adaptive] rqh=1 probe: timeout after 1.5s (128KB stall) — CDN enforcing SABR, skipping composition"
                )
                return false
            }
        }

        let videoAsset = AVURLAsset(url: videoURL, options: ["AVURLAssetHTTPHeaderFieldsKey": assetHeaders])
        let audioAsset = AVURLAsset(url: audioURL, options: ["AVURLAssetHTTPHeaderFieldsKey": assetHeaders])

        do {
            // loadTracks can stall indefinitely when rqh=1 CDN URLs don't fail fast.
            // Detached tasks avoid main-actor scheduling pressure that made withThrowingTaskGroup unreliable.
            let vTracks: [AVAssetTrack]
            let aTracks: [AVAssetTrack]
            do {
                // Exempt clients get a shorter timeout: their bytes=0-0 probe passes but loadTracks stalls;
                // fast files load in ~0.4 s.
                let timeout =
                    profile.exemptFromRqh
                    ? PlaybackTuning.rqhExemptTrackLoadTimeout : PlaybackTuning.compositionTrackLoadTimeout
                if let box = await LoadedTracks.load(video: videoAsset, audio: audioAsset, timeout: timeout) {
                    vTracks = box.video
                    aTracks = box.audio
                } else {
                    let reason = "timed out after \(timeout.components.seconds)s or loadTracks failed"
                    playerLog.error("❌ [\(label)/adaptive] loadTracks \(reason) (rqh=\(videoRqh))")
                    return false
                }
            }

            guard let sourceVideoTrack = vTracks.first,
                let sourceAudioTrack = aTracks.first
            else {
                playerLog.error("❌ [\(label)/adaptive] no tracks in remote assets (rqh=\(videoRqh))")
                return false
            }

            let videoDuration = try await videoAsset.load(.duration)
            let timeRange = CMTimeRange(start: .zero, duration: videoDuration)
            let composition = AVMutableComposition()

            guard
                let compVideo = composition.addMutableTrack(
                    withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid),
                let compAudio = composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid)
            else {
                playerLog.error("❌ [\(label)/adaptive] could not add composition tracks")
                return false
            }

            try compVideo.insertTimeRange(timeRange, of: sourceVideoTrack, at: .zero)
            try compAudio.insertTimeRange(timeRange, of: sourceAudioTrack, at: .zero)

            playerLog.notice("✅ [\(label)/adaptive] composition built — testing playback for \(video.id)")
            // Written only now: the probe and track loads above may outlast this video's load.
            guard isCurrentLoad(video) else { return false }
            adoptCompositionInfo(info, label: label)
            session.lastAttemptedStreamURL = videoURL
            let compositeItem = AVPlayerItem(asset: composition)
            return await playPreparedItem(
                compositeItem, for: video, info: info, route: PlaybackRoute(.attempt(attempt)))
        } catch {
            let nsErr = error as NSError
            let httpStatus = (nsErr.userInfo[NSUnderlyingErrorKey] as? NSError)?.code == -12660 ? 403 : nsErr.code
            playerLog.error(
                "❌ [\(label)/adaptive] setup failed: domain=\(nsErr.domain) code=\(nsErr.code) httpStatus=\(httpStatus)"
            )
            return false
        }
    }

    /// The player answer, quality menu and captions of a composition about to play.
    private func adoptCompositionInfo(_ info: PlayerInfo, label: String) {
        playerInfo = info
        let newFormats = PlaybackQualityManager.deduplicatedVideoFormats(info.formats)
        // Never reduce quality options — same policy as attemptURL.
        let maxCurrentHeight = availableFormats.map(\.height).max() ?? 0
        let maxNewHeight = newFormats.map(\.height).max() ?? 0
        if newFormats.count > availableFormats.count || maxNewHeight > maxCurrentHeight || availableFormats.isEmpty {
            availableFormats = newFormats
        }
        playerLog.notice(
            "[\(label)/adaptive] availableFormats after dedup: input=\(info.formats.count) output=\(newFormats.count) kept=\(availableFormats.count) maxH=\(availableFormats.map(\.height).max() ?? 0)"
        )
        availableCaptions = info.captionTracks
        autoApplyCaptionPreference(tracks: info.captionTracks)
    }

    /// Swaps `compositeItem` into the player and runs the shared `.readyToPlay` bookkeeping
    /// (duration, seek restore, audio tracks, loading state, Phase 2). Extracted from
    /// `attemptComposition` so the tvOS AV1 DASH→HLS path can reuse it.
    func playPreparedItem(
        _ compositeItem: AVPlayerItem, for video: Video, info: PlayerInfo, route: PlaybackRoute
    ) async -> Bool {
        let label = route.description
        compositeItem.audioTimePitchAlgorithm = .spectral
        // Short startup buffer (0.5 s), reset after startup, as in the HLS paths.
        compositeItem.preferredForwardBufferDuration = 0.5
        Task { [weak compositeItem] in
            try? await Task.sleep(for: PlaybackTuning.startupBufferResetDelay)
            compositeItem?.preferredForwardBufferDuration = 0
        }
        // Guard cancellation and video identity before touching the player.
        guard isCurrentLoad(video) else {
            playerLog.notice(
                "⚠️ [\(label)/adaptive] fix235: task cancelled or video changed (current=\(currentVideo?.id ?? "nil") expected=\(video.id)) — aborting replaceCurrentItem"
            )
            return false
        }
        player.replaceCurrentItem(with: compositeItem)
        itemObserverTask?.cancel()

        for await status in compositeItem.statusStream(timeout: PlaybackTuning.itemStatusTimeout) {
            switch status {
            case .readyToPlay:
                guard isCurrentLoad(video) else { return false }
                playerLog.notice(
                    "[benchmark] readyToPlay — \(label)/adaptive — videoId=\(video.id) title=\(video.title)")
                playerLog.notice("✅ [\(label)/adaptive] readyToPlay")
                itemBecameReady(compositeItem)
                session.timeToPlayMs = Int(Date().timeIntervalSince(session.videoLoadStartedAt) * 1000)
                if session.timeToPlayMs > 4_000 {
                    AppLogger.logSlowVideoLoad(
                        videoId: video.id,
                        elapsedMs: session.timeToPlayMs,
                        streamType: "\(label)/adaptive",
                        hasError: false
                    )
                }
                guard await didStartPlayback(compositeItem, video: video, info: info, route: route)
                else { return false }
                startQualityPrefetch(video: video, info: info)
                return true
            case .failed:
                let nsErr = compositeItem.error as? NSError
                let httpStatus =
                    (nsErr?.userInfo[NSUnderlyingErrorKey] as? NSError)?.code == -12660 ? 403 : (nsErr?.code ?? -1)
                playerLog.error(
                    "❌ [\(label)/adaptive] AVPlayerItem failed: domain=\(nsErr?.domain ?? "?") code=\(nsErr?.code ?? -1) httpStatus=\(httpStatus)"
                )
                return false
            case .unknown:
                continue
            @unknown default:
                continue
            }
        }
        return false
    }
}
