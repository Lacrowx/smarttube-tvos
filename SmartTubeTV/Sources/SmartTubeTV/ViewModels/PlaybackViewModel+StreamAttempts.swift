import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Stream attempts
//
// Plays one stream of a client's answer (`StreamAttempt`): an HLS playlist or file through
// `attemptURL`, or an item a route prepared itself through `playPreparedItem`. The cascade that orders them is in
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
        guard !Task.isCancelled else {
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
        if !Task.isCancelled {
            HLSManifestCache.shared.invalidate(for: load.video.id, source: attempt.manifestCacheSource)
        }
        return false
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
