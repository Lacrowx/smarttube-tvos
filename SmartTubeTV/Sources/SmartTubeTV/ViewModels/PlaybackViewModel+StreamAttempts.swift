@preconcurrency import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Stream attempts
//
// Plays one stream of a client's answer (`StreamAttempt`): an HLS playlist or file through
// `attemptURL`, separate video and audio files through `attemptComposition`, or an item a route
// prepared itself through `playPreparedItem`. The cascade that orders them is in
// `PlaybackViewModel+Fallback.swift`.

extension PlaybackViewModel {

    /// Tries a single URL in AVPlayer. Returns true if `.readyToPlay` is received.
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
        // fix235: a stale exhaustiveRetry (cancelled by load() or stop()) must not swap the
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
                // Use a variant playlist URL directly rather than the master manifest URL.
                // The master manifest (hls_variant) stalls AVPlayer on manifest.googlevideo.com
                // because it requires session-level auth that AVPlayer's isolated network stack
                // cannot provide. Variant playlist URLs (hls_playlist) are directly downloadable
                // — yt-dlp confirms 720p in 13 s, 1080p in 29 s for the same video.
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
        // HLS playlists come from manifest.googlevideo.com; the user agent comes from the
        // client's HLS policy (`hlsPolicy.userAgent`), and every HLS request gets Origin +
        // Referer (browser-style headers).
        let hlsUA = hlsPolicy.userAgent
        var hlsHeaders: [String: String] = ["User-Agent": hlsUA]
        if isHLSManifest {
            hlsHeaders["Origin"] = "https://www.youtube.com"
            hlsHeaders["Referer"] = "https://www.youtube.com/"
        }

        let item: AVPlayerItem
        if applyHLSHints {
            // Use AVURLAsset with custom UA headers for HLS — AVFoundation handles
            // HLS natively and sends our YouTube UA for ALL requests (manifest +
            // segments). AetherEngine cannot be used here because FFmpegBuild has
            // no HTTP protocol handler, so segment sub-requests inside HLS always
            // fail regardless of the io_open callback approach.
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
        // Reduce startup latency: begin playback after 0.5 s of buffered content
        // (matches the primary HLS path). Reset to system default after readyToPlay.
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
                await didStartPlayback(item, video: video, info: info, route: PlaybackRoute(.attempt(attempt)))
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

    /// Composes a video-only + audio-only adaptive stream pair via `AVMutableComposition`.
    /// Returns true on successful `.readyToPlay`.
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

        // CDN probe for Android VR rqh=1 — avoids loadTracks timeout when CDN enforces
        // SABR at the content level. URLSession.data(for:) accumulates the full response
        // body before returning; if the CDN stalls mid-body the 1.5s timeout fires → nil.
        //
        // Range must cover the moov atom. The CDN returns HTTP 206 for small byte ranges
        // (including bytes=0-0 and bytes=0-1023) even for SABR-enforced videos — it
        // serves the initial container bytes (ftyp box, partial moov header) freely —
        // but then stalls larger sequential reads that AVURLAsset.loadTracks needs to
        // parse track metadata. The moov atom for a typical YouTube 720p video is
        // 20–200 KB; using bytes=0-131071 (128 KB) ensures we cover it. A stalling CDN
        // delivers a few KB then hangs; URLSession.data(for:) won't return until the
        // complete 128 KB body arrives, so the 1.5s timeout fires and we bail early.
        //
        // Timing: 128 KB at 148 Mbps ≈ 7 ms; at 10 Mbps ≈ 100 ms; stall → 1.5s.
        if videoRqh && profile.exemptFromRqh {
            var probeReq = URLRequest(url: videoURL)
            probeReq.setValue(ua, forHTTPHeaderField: "User-Agent")
            probeReq.setValue("bytes=0-131071", forHTTPHeaderField: "Range")
            probeReq.timeoutInterval = PlaybackTuning.rqhProbeTimeout / .seconds(1)
            if let (_, probeResp) = try? await URLSession(configuration: .ephemeral).data(for: probeReq),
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
                // CDN stalled before delivering 128 KB. This predicts loadTracks failure
                // (moov atom not accessible), so bail immediately rather than waiting 2s.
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
            // @MainActor task-group child tasks are subject to main-actor scheduling
            // pressure (XCTest accessibility callbacks), so withThrowingTaskGroup is
            // unreliable here even with Task.detached wrappers.
            //
            // Solution: use AsyncStream as a cross-thread coordination channel.
            // Both the loadTracks work AND the 8-second timeout run in fully-detached
            // tasks (thread pool, no actor isolation). Whichever finishes first yields
            // to the stream. The main-actor consumer resumes when either signal arrives,
            // regardless of main-actor scheduling pressure.
            let vTracks: [AVAssetTrack]
            let aTracks: [AVAssetTrack]
            do {
                // Timeout — prevents indefinite CDN hang for rqh=1 Bearer experiments.
                // AndroidVR gets 2s — the firstByte probe (Range: bytes=0-0) is a
                // false positive for rqh=1 CDN enforcement: the CDN serves the first byte (206)
                // but stalls actual AVURLAsset segment requests. fast non-rqh videos complete
                // loadTracks in ~0.4s, so 2s is a safe margin.
                // fix1/tvOS: 2s validated correct. fix_task240: apply same 2s cap to iOS — log
                // shows 8s × 2 (race + serial) = 16s wasted on `cnsKl2JouOc` class of video.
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
        // fix11: Fast-start — fire readyToPlay after 0.5 s of buffered content.
        // Without this, AVMutableComposition items use the system default heuristic
        // (effectively unconstrained), which adds 0.3–0.5 s to initial buffering.
        // Reset to system default (0) in a ramp Task so downstream buffering is
        // not constrained after startup (same pattern as HLS paths).
        compositeItem.preferredForwardBufferDuration = 0.5
        Task { [weak compositeItem] in
            try? await Task.sleep(for: PlaybackTuning.startupBufferResetDelay)
            compositeItem?.preferredForwardBufferDuration = 0
        }
        // fix235: Guard cancellation and video identity before touching the player.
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
                await didStartPlayback(compositeItem, video: video, info: info, route: route)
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
