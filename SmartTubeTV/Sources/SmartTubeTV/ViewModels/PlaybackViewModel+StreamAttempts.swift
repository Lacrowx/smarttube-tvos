import AVFoundation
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

    func attemptURL(_ url: URL, for load: PlaybackSession, info: PlayerInfo, attempt: StreamAttempt) async -> Bool {
        let label = attempt.description
        let quality = load.quality
        load.logStep("[\(label)] trying \(url.logDescription)")

        let hlsPolicy = HLSPlaybackPolicy.resolve(
            source: attempt.source, isHLS: attempt.isHLS,
            allowsVP9: settings.tvVideoCodec != .h264 && environment.decoders.vp9(),
            allowsHDR: AVPlayer.eligibleForHDRPlayback
        )
        let newFormats = hlsPolicy.menuFormats(from: info.formats)
        // The variant fetch comes before any write, so an attempt whose load was replaced
        // meanwhile leaves the next video's formats, user agent and quality cap alone.
        var fetchedVariants: (variants: [Int: URL], fromCache: Bool)?
        if let hlsURL = info.hlsURL, url == hlsURL {
            fetchedVariants = await hlsVariantURLs(for: hlsURL, of: load, attempt: attempt, policy: hlsPolicy)
        }
        // A stale exhaustiveRetry (cancelled by load() or stop()) must not swap the
        // AVPlayerItem under a correctly-playing video. No await from here to the swap.
        guard isCurrentLoad(load) else {
            playerLog.notice("[\(label)] another load came for \(load.video.id) — leaving the player alone")
            return false
        }
        load.playerInfo = info
        // Never reduce quality options for adaptive/HLS streams — preserve the richest set seen.
        // Exception: the muxed fallback always resets availableFormats to
        // the muxed-only formats. This prevents stale rqh=1-blocked adaptive formats from
        // appearing in the quality picker when they can never actually play.
        // Also reset for the tvOS VP9 stream: an earlier list's AV1 UHD entries would be
        // dropped by its codec filter below and hide the VP9 1440p/2160p entries.
        let maxCurrentHeight = quality.availableFormats.map(\.height).max() ?? 0
        let maxNewHeight = newFormats.map(\.height).max() ?? 0
        let isMuxedFallback = attempt.method == .muxed
        if isMuxedFallback || hlsPolicy.keepsVP9 || newFormats.count > quality.availableFormats.count
            || maxNewHeight > maxCurrentHeight || quality.availableFormats.isEmpty
        {
            quality.availableFormats = newFormats
        }
        playerLog.notice(
            "[\(label)] availableFormats after dedup: input=\(info.formats.count) output=\(newFormats.count) kept=\(quality.availableFormats.count) maxH=\(quality.availableFormats.map(\.height).max() ?? 0)"
        )
        load.captions.availableCaptions = info.captionTracks
        autoApplyCaptionPreference(tracks: info.captionTracks, to: load)

        var effectiveURL = url
        var applyHLSHints = false
        if let hlsURL = info.hlsURL, let fetchedVariants {
            let (allVariantURLs, variantsFromCache) = fetchedVariants
            let variantURLs =
                hlsPolicy.maximumHeight.map { cap in
                    allVariantURLs.filter { $0.key <= cap }
                } ?? allVariantURLs
            playerLog.notice(
                "[\(label)] HLS: hlsURL=yes variantCount=\(variantURLs.count) effectiveQuality=\(quality.effectiveQuality)"
            )
            if hlsPolicy.allowedVideoCodecs != nil {
                quality.availableFormats = quality.availableFormats.filter { format in
                    hlsPolicy.allowsFormat(height: format.height, mimeType: format.mimeType)
                }
            }
            if !variantURLs.isEmpty {
                quality.hlsVariantURLs = variantURLs
                quality.availableFormats = quality.availableFormats.filter { variantURLs.keys.contains($0.height) }
                // Variant playlists play where the master stalls on manifest.googlevideo.com (needs session auth
                // AVPlayer lacks); filtered or cached ones use the master.
                // Per-video pick (when set) takes precedence over the persisted default —
                // a mid-playback 403 recovery must not silently revert the user's choice.
                let preferredMaxH = hlsPolicy.cappedHeight(requested: quality.effectiveQuality.maxHeight)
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
            quality.configureHLSPlayback(
                userAgent: hlsPolicy.userAgent,
                maximumHeight: hlsPolicy.maximumHeight,
                allowedVideoCodecs: hlsPolicy.allowedVideoCodecs
            )
            quality.setSelectedFormatForCurrentPreference()
            applyHLSHints = true
        } else {
            playerLog.notice("[\(label)] non-HLS URL — no EXT-X-MEDIA, audio tracks will be unavailable")
        }

        load.lastAttemptedStreamURL = effectiveURL
        let headers = StreamHeaders(userAgent: hlsPolicy.userAgent, fromYouTubePage: attempt.isHLS)
        let item: AVPlayerItem
        if applyHLSHints {
            // AVFoundation's native HLS sends our UA on manifest and segment requests.
            let asset = quality.makeHLSAsset(url: effectiveURL, options: headers.assetOptions)
            playerLog.notice("[\(label)] HLS via AVURLAsset (native stack) url=\(effectiveURL.lastPathComponent)")
            item = AVPlayerItem(asset: asset)
        } else {
            item = AVPlayerItem(asset: AVURLAsset(url: effectiveURL, options: headers.assetOptions))
        }
        if applyHLSHints {
            if let maxH = hlsPolicy.cappedHeight(requested: quality.effectiveQuality.maxHeight) {
                item.preferredMaximumResolution = CGSize(width: CGFloat(maxH) * 4, height: CGFloat(maxH))
                item.preferredPeakBitRate = quality.peakBitRate(for: maxH)
                playerLog.notice(
                    "[\(label)] HLS ABR hints: maxH=\(maxH)p peakBitRate=\(quality.peakBitRate(for: maxH) / 1_000_000)Mbps (master URL preserved)"
                )
            } else {
                // Auto: remove all constraints so AVPlayer picks the best available variant.
                item.preferredMaximumResolution = .zero
                item.preferredPeakBitRate = 0
                playerLog.notice("[\(label)] HLS ABR hints cleared (Auto quality, unconstrained)")
            }
        }
        if await playPreparedItem(item, for: load, info: info, route: PlaybackRoute(.attempt(attempt))) { return true }
        if isCurrentLoad(load) {
            HLSManifestCache.shared.invalidate(for: load.video.id, source: attempt.manifestCacheSource)
        }
        return false
    }

    func attemptComposition(
        videoURL: URL, audioURL: URL,
        for load: PlaybackSession, info: PlayerInfo, attempt: StreamAttempt
    ) async -> Bool {
        let label = attempt.description
        let profile = attempt.profile
        // The files are signed for the client that answered: fetch them with its user agent.
        let files = CompositionFiles(video: videoURL, audio: audioURL, userAgent: profile.userAgent)
        load.logStep("[\(label)] composing \(files.logDescription)")

        if videoURL.absoluteString.contains("rqh=1") || videoURL.absoluteString.contains("/rqh/1") {
            guard profile.exemptFromRqh else {
                load.logStep("[\(label)] skipping rqh=1 (client=\(profile.name)) — not exempt")
                return false
            }
            guard await servesFirstBytes(of: files, for: load, label: label) else { return false }
        }
        do {
            // Exempt clients get a shorter timeout: their probe passes but the track load can stall;
            // fast files load in ~0.4 s.
            let timeout =
                profile.exemptFromRqh
                ? PlaybackTuning.rqhExemptTrackLoadTimeout : PlaybackTuning.compositionTrackLoadTimeout
            let composition = try await composition(of: files, timeout: timeout)
            // Written only now: the probe and track loads above may outlast this video's load.
            guard isCurrentLoad(load) else { return false }
            adoptCompositionInfo(info, for: load, label: label)
            load.lastAttemptedStreamURL = videoURL
            return await playPreparedItem(
                AVPlayerItem(asset: composition), for: load, info: info, route: PlaybackRoute(.attempt(attempt)))
        } catch {
            guard isCurrentLoad(load) else { return false }
            load.logStep("❌ [\(label)] \(error)", failed: true)
            return false
        }
    }

    /// Whether the CDN delivers the start of an rqh=1 video file, where its track list is. It answers
    /// small ranges but stalls larger reads; a stall times out at `rqhProbeTimeout` and predicts a
    /// stalled track load.
    private func servesFirstBytes(of files: CompositionFiles, for load: PlaybackSession, label: String) async -> Bool {
        var request = URLRequest(url: files.video, timeoutInterval: PlaybackTuning.rqhProbeTimeout / .seconds(1))
        request.setHeaders(StreamHeaders(userAgent: files.userAgent))
        request.setValue("bytes=0-131071", forHTTPHeaderField: "Range")
        let response = try? await environment.http.data(for: request, over: .probe).1
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            load.logStep("⚠️ [\(label)] rqh=1 probe: no answer in time — skipping composition")
            return false
        }
        guard status != 403, status != 401 else {
            load.logStep("❌ [\(label)] rqh=1 probe: HTTP \(status) — skipping composition")
            return false
        }
        playerLog.notice("[\(label)] rqh=1 probe: HTTP \(status) — proceeding")
        return true
    }

    /// The player answer, quality menu and captions of a composition about to play.
    private func adoptCompositionInfo(_ info: PlayerInfo, for load: PlaybackSession, label: String) {
        load.playerInfo = info
        let newFormats = PlaybackQualityManager.deduplicatedVideoFormats(info.formats)
        // Never reduce quality options — same policy as attemptURL.
        let maxCurrentHeight = load.quality.availableFormats.map(\.height).max() ?? 0
        let maxNewHeight = newFormats.map(\.height).max() ?? 0
        if newFormats.count > load.quality.availableFormats.count || maxNewHeight > maxCurrentHeight
            || load.quality.availableFormats.isEmpty
        {
            load.quality.availableFormats = newFormats
        }
        playerLog.notice(
            "[\(label)] availableFormats after dedup: input=\(info.formats.count) output=\(newFormats.count) kept=\(load.quality.availableFormats.count) maxH=\(load.quality.availableFormats.map(\.height).max() ?? 0)"
        )
        load.captions.availableCaptions = info.captionTracks
        autoApplyCaptionPreference(tracks: info.captionTracks, to: load)
    }

    /// Plays `item` for the load: true once it plays and the load's second phase has begun.
    func playPreparedItem(
        _ item: AVPlayerItem, for load: PlaybackSession, info: PlayerInfo, route: PlaybackRoute
    ) async -> Bool {
        let label = route.description
        let outcome = await install(item, for: load, startupBuffer: 0.5)
        switch outcome {
        case .ready:
            loadedItemBecameReady(item, for: load, label: label)
            guard await didStartPlayback(item, for: load, info: info, route: route) else { return false }
            startQualityPrefetch(for: load, info: info)
            return true
        case .failed, .timedOut:
            logFailure(outcome, label: label, in: load)
            return false
        case .superseded:
            return false
        }
    }
}
