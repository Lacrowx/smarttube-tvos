@preconcurrency import AVFoundation
import SmartTubeCore
import UIKit
import VideoToolbox
import os

private typealias VideoFormat = SmartTubeCore.VideoFormat

private let playerLog = CrashlyticsLogger(category: "Player")

/// Client-specific HLS settings used for both initial playback and quality changes.
struct HLSPlaybackPolicy: Equatable, Sendable {
    let userAgent: String
    let maximumHeight: Int?
    let filtersMasterManifest: Bool
    /// Video codecs the master manifest is filtered to (substring of `CODECS`); `nil` = no filter.
    let allowedVideoCodecs: [String]?

    /// - Parameters:
    ///   - allowsVP9: keep SDR VP9 (`vp09.00`) variants and drop the 1080p H.264 cap.
    ///   - allowsHDR: with `allowsVP9`, also keep HDR VP9 (`vp09.02`, PQ) variants.
    static func resolve(label: String, isHLS: Bool, allowsVP9: Bool = false, allowsHDR: Bool = false) -> Self {
        guard isHLS else {
            return Self(
                userAgent: InnerTubeClients.iOS.userAgent,
                maximumHeight: nil,
                filtersMasterManifest: false,
                allowedVideoCodecs: nil
            )
        }
        if label.localizedCaseInsensitiveContains("visionos") {
            return Self(
                userAgent: InnerTubeClients.VisionOS.userAgent,
                maximumHeight: allowsVP9 ? nil : InnerTubeClients.VisionOS.maximumHLSHeight,
                filtersMasterManifest: true,
                allowedVideoCodecs: allowsVP9
                    ? (allowsHDR ? ["avc1", "vp09.00", "vp09.02"] : ["avc1", "vp09.00"]) : ["avc1"]
            )
        }
        if label.contains("WebSafari") {
            return Self(
                userAgent: InnerTubeClients.WebSafari.userAgent,
                maximumHeight: nil,
                filtersMasterManifest: false,
                allowedVideoCodecs: nil
            )
        }
        return Self(
            userAgent: InnerTubeClients.iOS.userAgent,
            maximumHeight: nil,
            filtersMasterManifest: false,
            allowedVideoCodecs: nil
        )
    }

    /// tvOS: opts in to Apple's supplemental VP9 decoder (tvOS 26.2+) on first access and
    /// reports whether VP9 hardware decode is then available. Without the opt-in VideoToolbox
    /// reports no VP9 decoder; with it, Apple TV 4K plays YouTube's VP9 HLS variants at 2160p
    /// (measured: 3840×2160, 0 dropped frames). `AVURLAsset.isPlayableExtendedMIMEType` still
    /// says `false` for `vp09` afterwards, so it is not used as a gate. Always `false` on other
    /// platforms, which keep their existing stream selection.
    @MainActor static let vp9DecoderAvailable: Bool = {
        if #available(tvOS 26.2, *) {
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
        }
        return VTIsHardwareDecodeSupported(kCMVideoCodecType_VP9)
    }()

    /// Whether AV1 can be hardware-decoded (the tvOS "AV1" Video Codec choice).
    static var av1DecoderAvailable: Bool { VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) }

    func cappedHeight(requested: Int?) -> Int? {
        guard let maximumHeight else { return requested }
        return min(requested ?? maximumHeight, maximumHeight)
    }

    func allowsFormat(height: Int, mimeType: String) -> Bool {
        if let maximumHeight, height > maximumHeight { return false }
        // Adaptive WebM formats call SDR VP9 (profile 0) `codecs="vp9"`; HLS calls it `vp09.00`.
        let codecs = mimeType.replacingOccurrences(of: "\"vp9\"", with: "\"vp09.00\"")
        if let allowedVideoCodecs, !allowedVideoCodecs.contains(where: { codecs.contains($0) }) { return false }
        return true
    }

    /// Whether the master manifest keeps VP9 variants (tvOS with the VP9 decoder).
    var keepsVP9: Bool { allowedVideoCodecs?.contains("vp09.00") == true }

    /// Quality-menu formats for this stream. When VP9 variants are kept, YouTube's 1440p and
    /// 2160p exist only as VP9, which the adaptive formats list as WebM, so WebM VP9 is
    /// included, filtered to the allowed codecs, one entry per height and frame rate
    /// (H.264 first). Otherwise the usual MP4 list.
    func menuFormats(from formats: [SmartTubeCore.VideoFormat]) -> [SmartTubeCore.VideoFormat] {
        let mp4 = PlaybackQualityManager.deduplicatedVideoFormats(formats)
        guard keepsVP9 else { return mp4 }
        let vp9WebM = formats.filter {
            $0.url != nil && $0.height > 0 && $0.mimeType.hasPrefix("video/webm") && $0.codecShortLabel == "VP9"
        }
        var seen = Set<String>()
        return (mp4 + vp9WebM)
            .filter { allowsFormat(height: $0.height, mimeType: $0.mimeType) }
            .sorted {
                if $0.height != $1.height { return $0.height > $1.height }
                if $0.fps != $1.fps { return $0.fps > $1.fps }
                return $0.mimeType.contains("avc1") && !$1.mimeType.contains("avc1")
            }
            .filter { seen.insert("\($0.height)@\($0.fps)").inserted }
    }
}

// MARK: - Exhaustive Playback Retry

extension PlaybackViewModel {

    // MARK: - Entry Points

    /// Main retry entry point: the fallback after the primary routes, and the target of the
    /// recovery reloads.
    ///
    /// One pass asks the fallback clients in `FallbackCascade.sources` order: VisionOS,
    /// AndroidVR, the signed-in TV client (only when signed in), iOS, then the Android
    /// progressive file as the last resort. The first stream that plays ends the cascade.
    /// A second pass runs only when the first one saw a network error, never for "no playable
    /// stream". A blocked-network answer from any client stops the cascade at once and is
    /// shown to the user.
    func exhaustiveRetry(
        video: Video, originalError: Error?, playerInfo: PlayerInfo? = nil, cached: CachedVideoData? = nil
    ) async {
        // Testing override: --uitesting-force-stream-method restricts the retry to a
        // single named client so UI tests can probe one path at a time.
        if let method = StreamMethodProbeSupport.forcedStreamMethod {
            await probeStreamMethod(method, video: video)
            return
        }
        var pass = 1
        while true {
            guard !Task.isCancelled else { return }
            retryAttempts = pass
            isLoading = true
            retryStatusMessage = pass == 1 ? "Trying alternative sources\u{2026}" : "Retrying (\(pass)/3)\u{2026}"
            playerLog.notice("Fallback pass \(pass)/\(FallbackCascade.maxPasses) for \(video.id)")

            // Evict the stale cache entry so each pass gets fresh signed URLs.
            await VideoPreloadCache.shared.invalidatePlayerInfo(for: video.id)

            var sawNetworkError = false
            for source in FallbackCascade.sources(signedIn: hasAuthToken) {
                guard !Task.isCancelled else { return }
                do {
                    if try await playFallbackSource(source, video: video, pass: pass) { return }
                } catch {
                    if FallbackCascade.stopsCascade(error) {
                        playerLog.error("❌ blocked network reported by \(String(describing: source)) — \(error)")
                        self.error = error
                        isLoading = false
                        return
                    }
                    if FallbackCascade.isNetworkError(error) { sawNetworkError = true }
                    playerLog.notice("[\(String(describing: source))] player request failed: \(error)")
                }
            }

            guard FallbackCascade.runsAnotherPass(after: pass, sawNetworkError: sawNetworkError) else { break }
            pass += 1
        }

        guard !Task.isCancelled else { return }
        playerLog.error("❌ All fallback clients failed for \(video.id)")
        error = APIError.unavailable("Unable to play this video")
        isLoading = false
    }

    /// Asks one fallback client for the video and tries to play its answer. Returns whether a
    /// stream started; throws the client's request error.
    private func playFallbackSource(_ source: FallbackSource, video: Video, pass: Int) async throws -> Bool {
        switch source {
        case .visionOS:
            let info = try await api.fetchPlayerInfoVisionOS(videoId: video.id)
            return await tryAllStreams(video: video, info: info, label: "VisionOS[\(pass)]", skipMuxed: true)
        case .androidVR:
            let info = try await api.fetchPlayerInfoAndroidVR(videoId: video.id)
            return await tryAllStreams(video: video, info: info, label: "AndroidVR[\(pass)]", skipMuxed: true)
        case .signedInTV:
            let info = try await api.fetchPlayerInfoAuthenticated(videoId: video.id)
            return await tryAllStreams(video: video, info: info, label: "TVAuth[\(pass)]", skipMuxed: true)
        case .iOS:
            let info = try await api.fetchPlayerInfo(videoId: video.id)
            await VideoPreloadCache.shared.store(playerInfo: info, for: video.id)
            return await tryAllStreams(video: video, info: info, label: "iOS[\(pass)]", skipMuxed: true)
        case .androidProgressive:
            let info = try await api.fetchPlayerInfoAndroid(videoId: video.id)
            guard info.bestMuxedDownloadURL != nil else { return false }
            retryStatusMessage = "Using fallback stream\u{2026}"
            guard await tryAllStreams(video: video, info: info, label: "Android[\(pass)]/muxed") else { return false }
            // The progressive file is low quality: try AndroidVR again in the background.
            Task { [weak self] in await self?.backgroundQualityUpgrade(video: video) }
            return true
        }
    }

    // MARK: - Background upgrade

    /// Background quality upgrade after the Android progressive file (360p) started playing.
    ///
    /// Fires after a 700 ms stabilisation delay so the initial `readyToPlay` playback is
    /// already running, then asks AndroidVR again. On success, replaces the current
    /// AVPlayerItem at the current playback position (saved to `savedPositionToRestore`);
    /// on failure, stays on the progressive file silently — no error shown to the user.
    func backgroundQualityUpgrade(video: Video) async {
        // Stabilisation delay — let readyToPlay fire and playback begin before replacing the item.
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard !Task.isCancelled else { return }
        // Bail if the user navigated to a different video while we were waiting.
        guard currentVideo?.id == video.id else {
            playerLog.notice("[VR→HLS/upgrade] video changed — cancelling quality upgrade")
            return
        }

        // Try AndroidVR adaptive (CDN-exempt rqh=1, no HLS needed).
        // Useful when muxed (360p) is playing and AndroidVR can deliver 1080p+ via adaptive
        // composition. The 2s loadTracks timeout applies — if CDN stalls we bail quickly.
        // Position is saved so the upgraded stream resumes from current playback point.
        //
        // On failure: keep availableFormats = AndroidVR's format list (so the quality picker
        // shows e.g. 1080p/720p options).
        guard !Task.isCancelled, currentVideo?.id == video.id else { return }
        do {
            let vrInfo = try await api.fetchPlayerInfoAndroidVR(videoId: video.id)
            guard !Task.isCancelled, currentVideo?.id == video.id else { return }
            let vrPos = currentTime
            if vrPos > 0.5 { savedPositionToRestore = vrPos }
            if await tryAllStreams(
                video: video, info: vrInfo,
                label: "muxed→upgrade/AndroidVR", skipMuxed: true)
            {
                playerLog.notice("[upgrade] ✅ quality upgrade via AndroidVR adaptive complete")
                return
            }
            savedPositionToRestore = nil
            // Upgrade failed: availableFormats now has AndroidVR's list (set by attemptComposition)
            // which is correct — user can see quality options and tap to trigger a retry.
            playerLog.notice(
                "[upgrade] AndroidVR adaptive failed — \(availableFormats.count) formats visible in picker"
            )
        } catch {
            playerLog.notice("[upgrade] AndroidVR fetch failed: \(error)")
        }

        playerLog.notice("[upgrade] no quality upgrade available — staying on muxed stream")
    }

    /// Kept for the `PlaybackQualityManagerDelegate` protocol.
    /// Quality-switch 403 errors start a fresh fallback cascade.
    func retryWith403Recovery(video: Video, originalError: Error?) async {
        playerLog.notice("403 recovery (quality switch) — exhaustive retry for \(video.id)")
        // Capture the current playback position so the new stream resumes from here.
        // Without this, attemptComposition / attemptURL have no seekTo target and the
        // new item starts from t=0 — causing the position-preservation assertion to fail.
        let pos = currentTime
        if pos > 0 {
            savedPositionToRestore = pos
        }
        retryAttempts = 0
        await exhaustiveRetry(video: video, originalError: originalError)
    }

    // MARK: - Stream Exhaustion

    /// Tries HLS → adaptive composition → (optionally) muxed direct from one PlayerInfo.
    /// Returns true if any stream starts playing successfully.
    /// - Parameter skipMuxed: When `true`, the muxed direct-MP4 fallback is skipped so that
    ///   the caller can try higher-priority clients before accepting the 360p muxed last-resort.
    func tryAllStreams(
        video: Video, info: PlayerInfo, label: String,
        skipMuxed: Bool = false
    ) async -> Bool {
        let hasHLS = info.hlsURL != nil
        let hasDASH = info.dashURL != nil
        let hasAdaptiveVideo = qualityCapVideoURL(from: info.formats) != nil
        let hasAdaptiveAudio = info.bestAdaptiveAudioURL != nil
        let hasMuxed = info.bestMuxedDownloadURL != nil
        // Diagnostic: show first adaptive video URL prefix to detect SABR (c=TVHTML5) vs standard
        let firstAdaptiveURL =
            info.formats.first(where: {
                $0.mimeType.hasPrefix("video/mp4") && !$0.mimeType.contains(", ") && $0.url != nil
            })?.url?.absoluteString.prefix(200) ?? "none"
        playerLog.notice(
            "[\(label)] streams: HLS=\(hasHLS) DASH=\(hasDASH) adaptiveVideo=\(hasAdaptiveVideo) adaptiveAudio=\(hasAdaptiveAudio) muxed=\(hasMuxed) skipMuxed=\(skipMuxed) firstAdaptiveURL=\(firstAdaptiveURL)"
        )

        // 1. HLS manifest — best quality, native AVPlayer ABR, alternate audio renditions
        if let hlsURL = info.hlsURL {
            playerLog.notice("[\(label)] Trying HLS")
            if await attemptURL(hlsURL, for: video, info: info, label: "\(label)/HLS") { return true }
            playerLog.notice("[\(label)] HLS failed — trying adaptive composition")
        }

        // 2. Adaptive composition — video-only + audio-only; avoids muxed CDN pot restrictions
        if let videoURL = qualityCapVideoURL(from: info.formats),
            let audioURL = info.bestAdaptiveAudioURL
        {
            // Guard: if every adaptive video URL is SABR (c=TVHTML5), AVURLAsset.loadTracks
            // will stall for 60 s then return -11828 "Cannot Open". Skip composition entirely
            // and let exhaustiveRetry's WKWebView path handle the video instead.
            if info.containsSabrFormats {
                playerLog.notice(
                    "[\(label)] All adaptive video URLs are SABR (c=TVHTML5) — skipping loadTracks stall, falling through"
                )
                // Guard: if every adaptive video URL has rqh=1, AVURLAsset.loadTracks stalls
                // for ~8 s on the CDN's byte-range probe because rqh=1 requires CDN auth that
                // URLSession cannot provide (same class of stall as SABR but shorter timeout).
                // Skip composition and fall through.
            } else if info.containsRqhAdaptiveFormats {
                // ANDROID_VR is exempt from CDN rqh=1 enforcement (no GVS_PO_TOKEN_POLICY
                // defined for android_vr per yt-dlp source). attemptComposition also has
                // this exemption via isAndroidVR, but it was unreachable from here because
                // this guard returned early before calling it. Allow VR through directly.
                let isAndroidVRLabel = label.contains("AndroidVR") || label.contains("ANDROID_VR")
                if isAndroidVRLabel {
                    playerLog.notice(
                        "[\(label)] rqh=1 but ANDROID_VR exempt — attempting adaptive composition"
                    )
                    if await attemptComposition(
                        videoURL: videoURL, audioURL: audioURL,
                        for: video, info: info, label: label)
                    {
                        return true
                    }
                    playerLog.notice("[\(label)] rqh=1 adaptive composition failed — falling through")
                } else {
                    playerLog.notice(
                        "[\(label)] All adaptive video URLs are rqh=1 — skipping 8 s loadTracks stall, falling through")
                }
            } else {
                playerLog.notice("[\(label)] Trying adaptive composition")
                if await attemptComposition(
                    videoURL: videoURL, audioURL: audioURL,
                    for: video, info: info, label: label)
                {
                    return true
                }
                // A background prefetch may have stored an HLS URL in the cache while adaptive
                // was running (confirmed in logs: hls=true stored mid-retry for LSMQ3U1Thzw).
                // Check before falling through to muxed — HLS gives us multi-audio track support.
                let freshCachedInfo = await VideoPreloadCache.shared.consume(videoId: video.id).playerInfo
                if let freshHLSURL = freshCachedInfo?.hlsURL, freshHLSURL != info.hlsURL {
                    playerLog.notice("[\(label)] HLS URL appeared in cache after adaptive failed — trying HLS")
                    if await attemptURL(
                        freshHLSURL, for: video, info: freshCachedInfo!,
                        label: "\(label)/HLS-late")
                    {
                        return true
                    }
                }
                playerLog.notice("[\(label)] Adaptive composition failed — trying muxed")
            }
        }

        // 3. Muxed direct MP4 (itag=18, 360p — last resort, skipped when skipMuxed=true)
        if !skipMuxed, let muxedURL = info.bestMuxedDownloadURL {
            // Guard: TVHTML5 SABR-protocol URLs serve binary data, not a standard MP4 container.
            // AVPlayer returns -11828 (AVFoundationErrorDomain "Cannot Open") for these.
            if muxedURL.absoluteString.contains("c=TVHTML5") {
                playerLog.notice("[\(label)] Skipping SABR muxed URL (c=TVHTML5) — not a playable MP4")
            } else {
                playerLog.notice("[\(label)] Trying muxed")
                let muxedItag =
                    muxedURL.absoluteString
                    .components(separatedBy: "&")
                    .first(where: { $0.contains("itag=") })
                    .flatMap { $0.components(separatedBy: "=").last } ?? "?"
                let muxedBitrate =
                    info.formats.first(where: { $0.url == muxedURL })?.bitrate.map { "\($0/1000)kbps" } ?? "?"
                playerLog.notice(
                    "[\(label)] muxed candidate: itag=\(muxedItag) bitrate=\(muxedBitrate) url=\(muxedURL.absoluteString.prefix(100))"
                )
                if await attemptURL(muxedURL, for: video, info: info, label: "\(label)/muxed") { return true }
                playerLog.notice("[\(label)] Muxed failed — no more alternatives for this client")
            }
        }

        return false
    }

    // MARK: - Attempt Helpers

    /// Tries a single URL in AVPlayer. Returns true if `.readyToPlay` is received.
    /// `statusStream` finishes after `.readyToPlay`, `.failed` or `PlaybackTuning.itemStatusTimeout`.
    private func attemptURL(_ url: URL, for video: Video, info: PlayerInfo, label: String) async -> Bool {
        playerLog.notice("[\(label)]: \(url.absoluteString.prefix(120))")

        playerInfo = info
        let isHLSManifest = label.contains("/HLS")
        let hlsPolicy = HLSPlaybackPolicy.resolve(
            label: label, isHLS: isHLSManifest,
            allowsVP9: settings.tvVideoCodec != .h264 && HLSPlaybackPolicy.vp9DecoderAvailable,
            allowsHDR: AVPlayer.eligibleForHDRPlayback
        )
        let newFormats = hlsPolicy.menuFormats(from: info.formats)
        // Never reduce quality options for adaptive/HLS streams — preserve the richest set seen.
        // Exception: muxed fallback (label contains "/muxed") always resets availableFormats to
        // the muxed-only formats. This prevents stale rqh=1-blocked adaptive formats from
        // appearing in the quality picker when they can never actually play.
        // Also reset for the tvOS VP9 stream: an earlier list's AV1 UHD entries would be
        // dropped by its codec filter below and hide the VP9 1440p/2160p entries.
        let maxCurrentHeight = availableFormats.map(\.height).max() ?? 0
        let maxNewHeight = newFormats.map(\.height).max() ?? 0
        let isMuxedFallback = label.contains("/muxed")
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
        if let hlsURL = info.hlsURL, url == hlsURL {
            let (allVariantURLs, variantsFromCache) = await hlsVariantURLs(
                for: hlsURL, videoId: video.id, label: label, policy: hlsPolicy)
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

        lastAttemptedStreamURL = effectiveURL
        // WebSafari HLS variant playlists are served from manifest.googlevideo.com and
        // signed for a browser WEB client. The CDN checks that the requesting UA matches
        // a web browser; sending the iOS YouTube UA returns 403. Use the Safari macOS UA
        // for WebSafari HLS, and Origin + Referer for all HLS (browser-style headers).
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
            try? await Task.sleep(for: .seconds(5))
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
        // fix235: Guard cancellation and video identity immediately before touching the player.
        // Covers adaptive/muxed paths: a stale exhaustiveRetry (cancelled by load() or stop())
        // must not swap the AVPlayerItem under a correctly-playing video.
        guard !Task.isCancelled, currentVideo?.id == video.id else {
            playerLog.notice(
                "⚠️ [\(label)] fix235: task cancelled or video changed (current=\(currentVideo?.id ?? "nil") expected=\(video.id)) — aborting replaceCurrentItem"
            )
            return false
        }
        player.replaceCurrentItem(with: item)
        itemObserverTask?.cancel()

        for await status in item.statusStream(timeout: PlaybackTuning.itemStatusTimeout) {
            switch status {
            case .readyToPlay:
                playerLog.notice("[benchmark] readyToPlay — \(label) — videoId=\(video.id) title=\(video.title)")
                playerLog.notice("✅ [\(label)] readyToPlay")
                itemBecameReady(item)
                timeToPlayMs = Int(Date().timeIntervalSince(videoLoadStartedAt) * 1000)
                lastSuccessfulStreamType = label
                if timeToPlayMs > 4_000 {
                    CrashlyticsLogger.recordSlowVideoLoad(
                        videoId: video.id,
                        elapsedMs: timeToPlayMs,
                        streamType: label,
                        hasError: false
                    )
                }
                player.rate = Float(effectivePlaybackSpeed)
                isPlaying = true
                launchPhase2(video: video, info: info)
                return true
            case .failed:
                let err = item.error.map { "\($0)" } ?? "nil"
                let nsErr = item.error as? NSError
                let failURL =
                    nsErr?.userInfo[NSURLErrorFailingURLStringErrorKey] as? String
                    ?? nsErr?.userInfo["NSErrorFailingURLKey"] as? String
                playerLog.error("❌ [\(label)] AVPlayerItem failed: \(err)")
                let failedSource = HLSManifestCache.source(forAttemptLabel: label)
                HLSManifestCache.shared.invalidate(for: video.id, source: failedSource)
                if let failURL {
                    playerLog.error("❌ [\(label)] failing URL: \(failURL.prefix(200))")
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
    private func attemptComposition(
        videoURL: URL, audioURL: URL,
        for video: Video, info: PlayerInfo, label: String
    ) async -> Bool {
        let videoItag =
            URLComponents(url: videoURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "itag" })?.value ?? "?"
        let audioItag =
            URLComponents(url: audioURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "itag" })?.value ?? "?"
        let videoRqh = videoURL.absoluteString.contains("rqh=1") || videoURL.absoluteString.contains("/rqh/1")

        // Use the client UA that matches the URL's signing client.
        let clientParam =
            URLComponents(url: videoURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "c" })?.value?.uppercased() ?? ""

        // Skip every rqh=1 stream by default.
        // Exception: TVAuth (TVHTML5) with a valid Bearer token. The official YouTube TV
        // app plays TVHTML5 rqh=1 adaptive streams — the Bearer token may
        // satisfy CDN auth for authenticated TV sessions. An 8-second timeout (added to
        // the raceStream below) prevents indefinite hangs if the CDN holds the connection.
        let isTVAuthBearer = label.contains("TVAuth") && hasAuthToken && currentAuthToken != nil
        let isAndroidVR = clientParam == "ANDROID_VR"
        if videoRqh && !isTVAuthBearer && !isAndroidVR {
            playerLog.notice("[\(label)/adaptive] skipping rqh=1 (client=\(clientParam)) — not exempt")
            return false
        }
        if videoRqh {
            playerLog.notice("[\(label)/adaptive] attempting rqh=1 TVAuth with Bearer — CDN auth experiment")
        }
        let ua: String
        switch clientParam {
        case "ANDROID_VR": ua = InnerTubeClients.AndroidVR.userAgent
        case "ANDROID": ua = InnerTubeClients.Android.userAgent
        case "VISIONOS": ua = InnerTubeClients.VisionOS.userAgent
        case "TVHTML5": ua = InnerTubeClients.TV.userAgent
        case "MWEB": ua = InnerTubeClients.MWEB.userAgent
        case "WEB_CREATOR": ua = InnerTubeClients.Web.userAgent
        default: ua = InnerTubeClients.iOS.userAgent
        }

        playerLog.notice("[\(label)/adaptive] videoItag=\(videoItag) client=\(clientParam) audioItag=\(audioItag)")

        playerInfo = info
        let newFormats = Self.deduplicatedVideoFormats(info.formats)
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

        // Inject Bearer only for TVAuth (TVHTML5 authenticated) — CDN validates the
        // TV session token for rqh=1 streams. Android VR uses Oculus UA without OAuth;
        // injecting a TV Bearer token causes CDN to hold the connection and reject it.
        var assetHeaders: [String: String] = ["User-Agent": ua]
        if videoRqh && isTVAuthBearer, let token = currentAuthToken {
            assetHeaders["Authorization"] = "Bearer \(token)"
            playerLog.notice("[\(label)/adaptive] injecting Bearer auth into CDN headers for TVAuth rqh=1")
        }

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
        // TVAuth with Bearer is intentionally excluded — injecting an OAuth token into
        // a bare URLSession changes CDN session state, separate from AVURLAsset context.
        if videoRqh && isAndroidVR {
            var probeReq = URLRequest(url: videoURL)
            probeReq.setValue(ua, forHTTPHeaderField: "User-Agent")
            probeReq.setValue("bytes=0-131071", forHTTPHeaderField: "Range")
            probeReq.timeoutInterval = 1.5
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
                // AVAssetTrack is not Sendable in Swift 6 strict mode.
                // Wrap the pair so AsyncStream<TrackBox?> satisfies Sendable.
                // Ownership is transferred atomically through the stream; no concurrent
                // access occurs after the box is read on the main actor.
                struct TrackBox: @unchecked Sendable {
                    let video: [AVAssetTrack]
                    let audio: [AVAssetTrack]
                }
                let (raceStream, raceCont) = AsyncStream<TrackBox?>.makeStream()

                // loadTracks on thread pool — yields result or nil on error
                Task.detached {
                    let box: TrackBox? = try? await { () async throws -> TrackBox in
                        async let v = videoAsset.loadTracks(withMediaType: .video)
                        async let a = audioAsset.loadTracks(withMediaType: .audio)
                        let (vv, aa) = try await (v, a)
                        return TrackBox(video: vv, audio: aa)
                    }()
                    raceCont.yield(box)
                    raceCont.finish()
                }

                // Timeout task — prevents indefinite CDN hang for rqh=1 Bearer experiments.
                // After finish() is called by either task, subsequent yield/finish are no-ops.
                // On tvOS/iOS: AndroidVR gets 2s — the firstByte probe (Range: bytes=0-0) is a
                // false positive for rqh=1 CDN enforcement: the CDN serves the first byte (206)
                // but stalls actual AVURLAsset segment requests. fast non-rqh videos complete
                // loadTracks in ~0.4s, so 2s is a safe margin on both platforms.
                // fix1/tvOS: 2s validated correct. fix_task240: apply same 2s cap to iOS — log
                // shows 8s × 2 (race + serial) = 16s wasted on `cnsKl2JouOc` class of video.
                let isVRAttempt = clientParam == "ANDROID_VR"
                let timeoutNs: UInt64 = isVRAttempt ? 2_000_000_000 : 3_000_000_000
                Task.detached {
                    try? await Task.sleep(nanoseconds: timeoutNs)
                    raceCont.yield(nil)
                    raceCont.finish()
                }

                if let firstOrNil = await raceStream.first(where: { @Sendable _ in true }),
                    let box = firstOrNil
                {
                    vTracks = box.video
                    aTracks = box.audio
                } else {
                    let timeoutSec = isVRAttempt ? 2 : 3
                    let reason = "timed out after \(timeoutSec)s or loadTracks failed"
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
            lastAttemptedStreamURL = videoURL
            let compositeItem = AVPlayerItem(asset: composition)
            return await playPreparedItem(compositeItem, for: video, info: info, label: label)
        } catch {
            let nsErr = error as NSError
            let httpStatus = (nsErr.userInfo[NSUnderlyingErrorKey] as? NSError)?.code == -12660 ? 403 : nsErr.code
            playerLog.error(
                "❌ [\(label)/adaptive] setup failed: domain=\(nsErr.domain) code=\(nsErr.code) httpStatus=\(httpStatus)"
            )
            return false
        }
    }

    /// Swaps `compositeItem` into the player and runs the shared `.readyToPlay` bookkeeping
    /// (duration, seek restore, audio tracks, loading state, Phase 2). Extracted from
    /// `attemptComposition` so the tvOS AV1 DASH→HLS path can reuse it.
    func playPreparedItem(
        _ compositeItem: AVPlayerItem, for video: Video, info: PlayerInfo, label: String
    ) async -> Bool {
        compositeItem.audioTimePitchAlgorithm = .spectral
        // fix11: Fast-start — fire readyToPlay after 0.5 s of buffered content.
        // Without this, AVMutableComposition items use the system default heuristic
        // (effectively unconstrained), which adds 0.3–0.5 s to initial buffering.
        // Reset to system default (0) in a ramp Task so downstream buffering is
        // not constrained after startup (same pattern as HLS paths).
        compositeItem.preferredForwardBufferDuration = 0.5
        Task { [weak compositeItem] in
            try? await Task.sleep(for: .seconds(5))
            compositeItem?.preferredForwardBufferDuration = 0
        }
        // fix235: Guard cancellation and video identity before touching the player.
        guard !Task.isCancelled, currentVideo?.id == video.id else {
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
                playerLog.notice(
                    "[benchmark] readyToPlay — \(label)/adaptive — videoId=\(video.id) title=\(video.title)")
                playerLog.notice("✅ [\(label)/adaptive] readyToPlay")
                itemBecameReady(compositeItem)
                timeToPlayMs = Int(Date().timeIntervalSince(videoLoadStartedAt) * 1000)
                if timeToPlayMs > 4_000 {
                    CrashlyticsLogger.recordSlowVideoLoad(
                        videoId: video.id,
                        elapsedMs: timeToPlayMs,
                        streamType: "\(label)/adaptive",
                        hasError: false
                    )
                }
                player.rate = Float(effectivePlaybackSpeed)
                isPlaying = true
                launchPhase2(video: video, info: info)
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

    private func launchPhase2(video: Video, info: PlayerInfo, cached: CachedVideoData? = nil) {
        phase2Task?.cancel()
        phase2Task = Task(priority: .utility) { [weak self] in
            // Use the caller-supplied cached data when available so Phase 2 can use
            // already-consumed nextInfo/endCards/sponsorSegments instead of re-fetching.
            // Falls back to empty (full network fetch) when no cached data is passed
            // (e.g. from the 3-attempt retry loop which doesn't have the original cached struct).
            let p2Cached =
                cached
                ?? CachedVideoData(
                    playerInfo: nil, trackingURLs: nil, nextInfo: nil,
                    endCards: nil, sponsorSegments: nil, deArrowBranding: nil,
                    staleFields: []
                )
            await self?.loadAsyncPhase2(
                video: video, cached: p2Cached, info: info,
                cachedTrackingURLs: cached?.trackingURLs ?? nil, authTrackingTask: nil,
                sponsorCached: cached?.sponsorSegments != nil
            )
        }
        // Background pre-warming runs alongside phase2:
        //  • muxed fallback → fetch AndroidVR playerInfo so quality-tap skips 403 recovery
        //  • adaptive playing → pre-warm tracks for the user's preferred quality tier
        prefetchTask?.cancel()
        if info.bestAdaptiveAudioURL == nil {
            prefetchTask = Task(priority: .utility) { [weak self] in
                await self?.fetchAndCacheAdaptivePlayerInfo(video: video, muxedInfo: info)
            }
        } else if settings.preferredQuality != .auto {
            prefetchTask = Task(priority: .utility) { [weak self] in
                await self?.prefetchPreferredQualityTracks(info: info)
            }
        }
    }

    /// Called from `launchPhase2` when muxed 360p is the only available stream
    /// (`info.bestAdaptiveAudioURL == nil`).  Fetches AndroidVR player info in the
    /// background and upgrades `self.playerInfo` so that the first quality-tap skips
    /// the 17-second 403-recovery cycle.
    private func fetchAndCacheAdaptivePlayerInfo(video: Video, muxedInfo: PlayerInfo) async {
        playerLog.notice("[prefetch] muxed fallback — fetching AndroidVR playerInfo in background")
        do {
            let vrInfo = try await api.fetchPlayerInfoAndroidVR(videoId: video.id)
            guard !Task.isCancelled else { return }
            guard vrInfo.bestAdaptiveAudioURL != nil else {
                playerLog.notice("[prefetch] AndroidVR returned no adaptive audio — playerInfo not upgraded")
                return
            }
            guard currentVideo?.id == video.id, playerInfo?.bestAdaptiveAudioURL == nil else {
                playerLog.notice("[prefetch] playerInfo already upgraded or video changed — discarding prefetch result")
                return
            }
            playerInfo = vrInfo
            let vrFormats = Self.deduplicatedVideoFormats(vrInfo.formats)
            let maxCurrentH = availableFormats.map(\.height).max() ?? 0
            let maxVRH = vrFormats.map(\.height).max() ?? 0
            // Only update availableFormats (quality-picker options) when at least one format
            // is rqh-free. rqh=1 formats are immediately reverted by reloadDASHItem's rqh guard
            // and should not appear in the picker.
            let hasRqhFreeFormat = vrFormats.contains { fmt in
                guard let url = fmt.url else { return false }
                return !PlaybackQualityManager.urlHasRqhEnforcement(url)
            }
            if hasRqhFreeFormat && (vrFormats.count > availableFormats.count || maxVRH > maxCurrentH) {
                availableFormats = vrFormats
            }
            playerLog.notice(
                "⚡ [prefetch] playerInfo upgraded to AndroidVR (\(vrFormats.count) formats) — quality switches skip 403 recovery"
            )
            await prefetchPreferredQualityTracks(info: vrInfo)
        } catch {
            playerLog.notice("[prefetch] background AndroidVR fetch failed: \(error)")
        }
    }

    /// Pre-loads `AVAssetTrack` arrays for `settings.preferredQuality` into
    /// `AVAssetTrackCache` so that the first quality-tap after initial playback
    /// is a cache hit rather than a CDN round-trip.
    private func prefetchPreferredQualityTracks(info: PlayerInfo) async {
        guard settings.preferredQuality != .auto,
            let maxH = settings.preferredQuality.maxHeight
        else { return }
        guard
            let videoURL = PlaybackQualityManager.selectBestVideoFormat(
                from: info.formats, preferredMaxHeight: maxH,
                preferH264: settings.prefersH264Formats
            )?.url,
            let audioURL = info.bestAdaptiveAudioURL
        else { return }
        if AVAssetTrackCache.shared.videoTracks(for: videoURL) != nil { return }
        let itag =
            URLComponents(url: videoURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "itag" })?.value ?? "?"
        let ua = InnerTubeClients.iOS.userAgent
        let videoAsset = AVURLAsset(url: videoURL, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": ua]])
        let audioAsset = AVURLAsset(url: audioURL, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": ua]])
        playerLog.notice("[prefetch] pre-warming tracks for preferredQuality=\(maxH)p (itag=\(itag))")
        struct PrefetchTrackBox: @unchecked Sendable {
            let video: [AVAssetTrack]
            let audio: [AVAssetTrack]
        }
        let (stream, cont) = AsyncStream<PrefetchTrackBox?>.makeStream()
        Task.detached {
            let box: PrefetchTrackBox? = try? await { () async throws -> PrefetchTrackBox in
                async let v = videoAsset.loadTracks(withMediaType: .video)
                async let a = audioAsset.loadTracks(withMediaType: .audio)
                let (vv, aa) = try await (v, a)
                return PrefetchTrackBox(video: vv, audio: aa)
            }()
            cont.yield(box)
            cont.finish()
        }
        Task.detached {
            try? await Task.sleep(for: .seconds(60))
            cont.yield(nil)
            cont.finish()
        }
        if let result = await stream.first(where: { @Sendable _ in true }),
            let box = result, !box.video.isEmpty, !box.audio.isEmpty
        {
            AVAssetTrackCache.shared.store(
                videoTracks: box.video, audioTracks: box.audio,
                videoURL: videoURL, audioURL: audioURL)
            playerLog.notice("⚡ [prefetch] tracks cached for preferredQuality=\(maxH)p (itag=\(itag))")
        } else {
            playerLog.notice("[prefetch] track prefetch timed out/failed for preferredQuality=\(maxH)p")
        }
    }

    /// Rebuilds the `AVMutableComposition` during a quality switch for DASH/MP4-only videos
    /// (where `hlsURL == nil`). Mirrors `attemptComposition` but does not reset `playerInfo`
    /// or `availableFormats` and does not call `launchPhase2` — this is a mid-playback swap.
    func rebuildCompositionForQuality(videoURL: URL, audioURL: URL, seekTo: TimeInterval) async {
        let videoItag =
            URLComponents(url: videoURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "itag" })?.value ?? "?"
        let audioItag =
            URLComponents(url: audioURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "itag" })?.value ?? "?"
        // Always use the iOS UA regardless of URL signing (c=ANDROID or c=IOS).
        // The initial attemptComposition path uses iOS UA for all URLs including
        // Android-client-signed ones, and it succeeds. Using Android UA for c=ANDROID
        // URLs was an incorrect assumption — it caused HTTP 403 instead of preventing it.
        let ua = InnerTubeClients.iOS.userAgent
        playerLog.notice("[quality/DASH] rebuilding composition — videoItag=\(videoItag) audioItag=\(audioItag) ua=iOS")

        let videoAsset = AVURLAsset(url: videoURL, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": ua]])
        let audioAsset = AVURLAsset(url: audioURL, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": ua]])

        do {
            // ── loadTracks with 60-second timeout ────────────────────────────────────
            // Without a timeout, rqh=1 CDN URLs hold the TCP connection open indefinitely,
            // causing quality-switch composition to hang forever (player stays at 360p).
            // The AsyncStream + Task.detached pattern mirrors attemptComposition to avoid
            // @MainActor scheduling pressure on withThrowingTaskGroup child tasks.
            let vTracks: [AVAssetTrack]
            let aTracks: [AVAssetTrack]
            let cachedV = AVAssetTrackCache.shared.videoTracks(for: videoURL)
            let cachedA = AVAssetTrackCache.shared.audioTracks(for: audioURL)
            if let cv = cachedV, let ca = cachedA, !cv.isEmpty, !ca.isEmpty {
                vTracks = cv
                aTracks = ca
                playerLog.notice("⚡ [quality/DASH] loadTracks cache hit (itag=\(videoItag)) — skipping CDN round-trip")
            } else {
                do {
                    struct TrackBox: @unchecked Sendable {
                        let video: [AVAssetTrack]
                        let audio: [AVAssetTrack]
                    }
                    let (raceStream, raceCont) = AsyncStream<TrackBox?>.makeStream()
                    Task.detached {
                        let box: TrackBox? = try? await { () async throws -> TrackBox in
                            async let v = videoAsset.loadTracks(withMediaType: .video)
                            async let a = audioAsset.loadTracks(withMediaType: .audio)
                            let (vv, aa) = try await (v, a)
                            return TrackBox(video: vv, audio: aa)
                        }()
                        raceCont.yield(box)
                        raceCont.finish()
                    }
                    Task.detached {
                        try? await Task.sleep(for: .seconds(10))
                        raceCont.yield(nil)
                        raceCont.finish()
                    }
                    if let firstOrNil = await raceStream.first(where: { @Sendable _ in true }),
                        let box = firstOrNil
                    {
                        vTracks = box.video
                        aTracks = box.audio
                        AVAssetTrackCache.shared.store(
                            videoTracks: vTracks, audioTracks: aTracks,
                            videoURL: videoURL, audioURL: audioURL)
                    } else {
                        playerLog.error(
                            "❌ [quality/DASH] loadTracks timed out after 10s — triggering 403 recovery retry")
                        selectedFormat = nil
                        if statsForNerdsVisible { updateStatsSnapshot() }
                        if let video = currentVideo {
                            await VideoPreloadCache.shared.invalidatePlayerInfo(for: video.id)
                            HLSManifestCache.shared.invalidate(for: video.id)
                            await retryWith403Recovery(video: video, originalError: nil)
                        }
                        return
                    }
                }
            }  // end cache-miss else
            // ─────────────────────────────────────────────────────────────────────────

            guard let sourceVideoTrack = vTracks.first,
                let sourceAudioTrack = aTracks.first
            else {
                playerLog.error("❌ [quality/DASH] no tracks in remote assets — triggering 403 recovery retry")
                selectedFormat = nil
                if statsForNerdsVisible { updateStatsSnapshot() }
                if let video = currentVideo {
                    await VideoPreloadCache.shared.invalidatePlayerInfo(for: video.id)
                    HLSManifestCache.shared.invalidate(for: video.id)
                    await retryWith403Recovery(video: video, originalError: nil)
                }
                return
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
                playerLog.error("❌ [quality/DASH] could not add composition tracks")
                selectedFormat = nil
                if statsForNerdsVisible { updateStatsSnapshot() }
                return
            }

            try compVideo.insertTimeRange(timeRange, of: sourceVideoTrack, at: .zero)
            try compAudio.insertTimeRange(timeRange, of: sourceAudioTrack, at: .zero)
            playerLog.notice("✅ [quality/DASH] composition built — swapping item")

            lastAttemptedStreamURL = videoURL
            let compositeItem = AVPlayerItem(asset: composition)
            isQualityChangePending = true
            isSwappingItem = true
            player.replaceCurrentItem(with: compositeItem)
            isSwappingItem = false
            itemObserverTask?.cancel()

            for await status in compositeItem.statusStream {
                switch status {
                case .readyToPlay:
                    let size = compositeItem.presentationSize
                    let benchVid = self.currentVideo?.id ?? "nil"
                    let benchTitle = self.currentVideo?.title ?? "nil"
                    playerLog.notice("[benchmark] readyToPlay — quality/DASH — videoId=\(benchVid) title=\(benchTitle)")
                    playerLog.notice(
                        "✅ [quality/DASH] readyToPlay — presentationSize=\(Int(size.width))x\(Int(size.height))")
                    isQualityChangePending = false
                    // Use currentTime (preserved by time observer freeze) instead of seekTo
                    // to honour any user seek that occurred during the DASH rebuild transition.
                    let seekTarget = currentTime > 0 ? currentTime : seekTo
                    playerLog.notice(
                        "[quality/DASH] readyToPlay — seekTarget=\(seekTarget)s (currentTime=\(currentTime)s savedSeekTo=\(seekTo)s)"
                    )
                    if seekTarget > 0 { seek(to: seekTarget) }
                    loadAudioTracks(from: compositeItem)
                    resumeAfterQualityChange()
                    return
                case .failed:
                    let itemError = compositeItem.error
                    let errStr = itemError.map { "\($0)" } ?? "nil"
                    playerLog.error("❌ [quality/DASH] AVPlayerItem failed: \(errStr) — triggering 403 recovery retry")
                    selectedFormat = nil
                    if statsForNerdsVisible { updateStatsSnapshot() }
                    if let video = currentVideo {
                        await recoverFailedQualitySwitch(video: video, error: itemError)
                    }
                    return
                case .unknown:
                    continue
                @unknown default:
                    continue
                }
            }
        } catch {
            playerLog.error("❌ [quality/DASH] composition build error: \(error) — triggering 403 recovery retry")
            selectedFormat = nil
            if statsForNerdsVisible { updateStatsSnapshot() }
            if let video = currentVideo {
                await recoverFailedQualitySwitch(video: video, error: error)
            }
        }
    }

    // MARK: - Helpers

    /// Returns the best adaptive video-only MP4 URL, respecting the user's quality preference.
    /// When `preferredQuality != .auto`, filters to formats at or below `maxHeight`, sorts
    /// by height descending then bitrate descending. Falls back to highest bitrate when no
    /// format meets the height cap.
    /// When `preferredQuality == .auto`, caps at the display's native resolution so the
    /// player never fetches a resolution higher than the screen can render.
    ///
    /// H.264 (avc1) is preferred over AV1 (av01) at any given resolution because Android-client
    /// AV1 streams require a proof-of-origin token (pot) that the app does not supply, causing
    /// systematic HTTP 403 errors on adaptive composition. H.264 streams are served without
    /// that restriction and are well-supported by AVFoundation.
    private func qualityCapVideoURL(from formats: [VideoFormat]) -> URL? {
        let maxH: Int
        if settings.preferredQuality != .auto, let h = settings.preferredQuality.maxHeight {
            maxH = h
        } else {
            // Auto: cap at the display's native resolution — no benefit loading higher
            // than what the screen can actually render.
            maxH = Self.displayMaxVideoHeight()
        }
        return PlaybackQualityManager.selectBestVideoFormat(
            from: formats,
            preferredMaxHeight: maxH,
            preferH264: true
        )?.url
    }

    /// Returns the maximum video height (pixels) that this display can render for
    /// landscape 16:9 content. Used to cap quality in Auto mode.
    ///
    /// The shorter native-pixel dimension equals the landscape height — the maximum
    /// video height the screen can actually show for standard 16:9 YouTube content.
    static func displayMaxVideoHeight() -> Int {
        let bounds = UIScreen.main.nativeBounds
        return Int(min(bounds.width, bounds.height))
    }

    // MARK: - HLS n-descrambling (simulator only)

    #if targetEnvironment(simulator)
    #endif

    // MARK: - yt-dlp HLS simulator fast-path

    #if targetEnvironment(simulator)
    #endif

    // MARK: - Single-method probe (testing only)

    /// Exercises exactly one stream-fetching client for `video` and attempts to play.
    ///
    /// Called from `exhaustiveRetry` when `StreamMethodProbeSupport.forcedStreamMethod`
    /// is set (via `--uitesting-force-stream-method=<method>`).  The result — success or
    /// failure — is observable through the existing `player.titleLabel` /
    /// `player.errorBanner` accessibility identifiers so UI tests need no extra wiring.
    ///
    /// - Parameters:
    ///   - method: One of `StreamMethodProbeSupport.knownMethods`.
    ///   - video: The video to probe.
    func probeStreamMethod(_ method: String, video: Video) async {
        playerLog.notice("[probe] starting single-method probe: \(method) for \(video.id)")
        isLoading = true
        retryStatusMessage = "Probing \(method)…"

        do {
            let info: PlayerInfo

            switch method {
            case "ios":
                info = try await api.fetchPlayerInfo(videoId: video.id)

            case "tvauth":
                info = try await api.fetchPlayerInfoAuthenticated(videoId: video.id)

            case "android":
                info = try await api.fetchPlayerInfoAndroid(videoId: video.id)

            case "android-vr":
                info = try await api.fetchPlayerInfoAndroidVR(videoId: video.id)

            case "visionos":
                info = try await api.fetchPlayerInfoVisionOS(videoId: video.id)

            case "web-creator":
                info = try await api.fetchPlayerInfoWebCreator(videoId: video.id)

            case "web-auth":
                info = try await api.fetchPlayerInfoWebAuthenticated(videoId: video.id)

            default:
                playerLog.error("[probe] unknown method '\(method)' — failing")
                error = APIError.unavailable("Unknown stream method '\(method)'")
                isLoading = false
                return
            }

            if await tryAllStreams(video: video, info: info, label: "probe/\(method)") {
                let desc = probeStreamDescription(for: info)
                probeStreamResult = desc
                playerLog.notice("[probe] ✅ \(method) succeeded for \(video.id) — \(desc)")
            } else {
                playerLog.error("[probe] ❌ \(method) returned no playable stream for \(video.id)")
                error = APIError.unavailable("No playable stream from \(method)")
                isLoading = false
            }
        } catch {
            playerLog.error("[probe] ❌ \(method) threw: \(error) for \(video.id)")
            self.error = error
            isLoading = false
        }
    }

    /// Returns a compact human-readable description of what a `PlayerInfo` offers:
    /// stream type + max video resolution. Used by `player.probeStreamResult` accessibility
    /// element so `StreamMethodProbeUITests` can capture the resolution per-test.
    private func probeStreamDescription(for info: PlayerInfo) -> String {
        let videoFormats = info.formats.filter {
            $0.mimeType.hasPrefix("video/") && !$0.mimeType.contains(", ") && $0.height > 0
        }
        let maxH = videoFormats.map(\.height).max() ?? 0
        let maxFPS = videoFormats.filter { $0.height == maxH }.map(\.fps).max() ?? 0
        let resLabel = maxH > 0 ? "\(maxH)p\(maxFPS > 30 ? "\(maxFPS)" : "")" : ""

        if info.hlsURL != nil {
            return resLabel.isEmpty ? "HLS" : "HLS \(resLabel)"
        }
        if maxH > 0 {
            let suffix = info.containsRqhAdaptiveFormats ? " rqh=1" : ""
            return "\(resLabel)\(suffix)"
        }
        // Muxed only
        let muxedFormats = info.formats.filter {
            $0.mimeType.hasPrefix("video/mp4") && $0.mimeType.contains(", ") && $0.height > 0
        }
        let muxedH = muxedFormats.map(\.height).max() ?? 0
        return muxedH > 0 ? "muxed \(muxedH)p" : "unknown"
    }
}

#if targetEnvironment(simulator)
#endif
