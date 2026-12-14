@preconcurrency import AVFoundation
import SmartTubeCore
import UIKit
import os

private typealias VideoFormat = SmartTubeCore.VideoFormat

private let playerLog = AppLogger(category: "Player")

// MARK: - Exhaustive Playback Retry

extension PlaybackViewModel {

    // MARK: - Entry Points

    /// Main retry entry point: the fallback after the primary routes, and the target of the
    /// recovery reloads.
    ///
    /// One pass asks the fallback clients in `FallbackCascade.sources` order: VisionOS,
    /// AndroidVR, iOS, then the Android progressive file as the last resort. The first stream that plays ends the cascade.
    /// A second pass runs only when the first one saw a network error, never for "no playable
    /// stream". A blocked-network answer from any client stops the cascade at once and is
    /// shown to the user.
    ///
    /// The first pass reuses the VisionOS answer this load already has (the stand-in for an
    /// iOS answer without URLs, or the VP9/AV1 path's); a later pass asks again for fresh URLs.
    func exhaustiveRetry(video: Video, originalError: Error?) async {
        var pass = 1
        while true {
            guard isCurrentLoad(video) else { return }
            session.retryAttempts = pass
            isLoading = true
            retryStatusMessage = FallbackCascade.statusMessage(pass: pass)
            playerLog.notice("Fallback pass \(pass)/\(FallbackCascade.maxPasses) for \(video.id)")

            // Evict the stale cache entry so each pass gets fresh signed URLs.
            await preloadCache.invalidatePlayerInfo(for: video.id)
            if pass > 1 { forgetVisionOSAnswer() }

            var sawNetworkError = false
            for source in FallbackCascade.sources {
                guard isCurrentLoad(video) else { return }
                do {
                    if try await playFallbackSource(source, video: video, pass: pass) { return }
                } catch {
                    guard isCurrentLoad(video) else { return }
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

        guard isCurrentLoad(video) else { return }
        playerLog.error("❌ All fallback clients failed for \(video.id)")
        error = APIError.unavailable("Unable to play this video")
        isLoading = false
    }

    /// Asks one fallback client for the video and tries to play its answer. Returns whether a
    /// stream started; throws the client's request error.
    private func playFallbackSource(_ source: FallbackSource, video: Video, pass: Int) async throws -> Bool {
        let profile = source.profile
        let info =
            profile.reusesLoadAnswer
            ? try await visionOSInfo(videoId: video.id).get() : try await profile.fetch(api, video.id)
        if profile.cacheable { await preloadCache.store(playerInfo: info, for: video.id) }
        let attempt = StreamAttempt(source, .cascade(pass: pass))
        guard profile.playsProgressiveFile else {
            return await tryAllStreams(video: video, info: info, attempt: attempt, skipMuxed: true)
        }
        guard info.bestMuxedDownloadURL != nil, isCurrentLoad(video) else { return false }
        retryStatusMessage = "Using fallback stream\u{2026}"
        guard await tryAllStreams(video: video, info: info, attempt: attempt) else { return false }
        // The progressive file is low quality: try AndroidVR again in the background.
        session.backgroundUpgradeTask?.cancel()
        session.backgroundUpgradeTask = loadBoundTask { [weak self] in
            await self?.backgroundQualityUpgrade(video: video)
        }
        return true
    }

    // MARK: - Background upgrade

    /// Background quality upgrade after the Android progressive file (360p) started playing.
    ///
    /// Fires after `PlaybackTuning.progressiveUpgradeDelay` so the initial `readyToPlay` playback is
    /// already running, then asks AndroidVR again. On success, replaces the current
    /// AVPlayerItem at the current playback position (saved to `savedPositionToRestore`);
    /// on failure, stays on the progressive file silently — no error shown to the user.
    func backgroundQualityUpgrade(video: Video) async {
        // Stabilisation delay — let readyToPlay fire and playback begin before replacing the item.
        try? await Task.sleep(for: PlaybackTuning.progressiveUpgradeDelay)
        // Bail if the user navigated to a different video while we were waiting.
        guard isCurrentLoad(video) else {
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
        do {
            let vrInfo = try await api.fetchPlayerInfoAndroidVR(videoId: video.id)
            guard isCurrentLoad(video) else { return }
            let vrPos = currentTime
            if vrPos > 0.5 { session.savedPositionToRestore = vrPos }
            if await tryAllStreams(
                video: video, info: vrInfo, attempt: StreamAttempt(.androidVR, .upgrade), skipMuxed: true)
            {
                playerLog.notice("[upgrade] ✅ quality upgrade via AndroidVR adaptive complete")
                return
            }
            session.savedPositionToRestore = nil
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
            session.savedPositionToRestore = pos
        }
        session.retryAttempts = 0
        // The VisionOS answer's URLs may be what failed.
        forgetVisionOSAnswer()
        await exhaustiveRetry(video: video, originalError: originalError)
    }

    // MARK: - Stream Exhaustion

    /// Tries HLS → adaptive composition → (optionally) muxed direct from one PlayerInfo.
    /// Returns true if any stream starts playing successfully.
    /// - Parameter skipMuxed: When `true`, the muxed direct-MP4 fallback is skipped so that
    ///   the caller can try higher-priority clients before accepting the 360p muxed last-resort.
    func tryAllStreams(
        video: Video, info: PlayerInfo, attempt: StreamAttempt,
        skipMuxed: Bool = false
    ) async -> Bool {
        let label = attempt.description
        let hasHLS = info.hlsURL != nil
        let hasDASH = info.dashURL != nil
        let hasAdaptiveVideo = qualityCapVideoURL(from: info.formats) != nil
        let hasAdaptiveAudio = info.bestAdaptiveAudioURL != nil
        let hasMuxed = info.bestMuxedDownloadURL != nil
        // Diagnostic: show first adaptive video URL prefix to detect SABR (c=TVHTML5) vs standard
        let firstAdaptiveURL =
            info.formats.first(where: {
                $0.mimeType.hasPrefix("video/mp4") && !$0.mimeType.contains(", ") && $0.url != nil
            })?.url?.logDescription ?? "none"
        playerLog.notice(
            "[\(label)] streams: HLS=\(hasHLS) DASH=\(hasDASH) adaptiveVideo=\(hasAdaptiveVideo) adaptiveAudio=\(hasAdaptiveAudio) muxed=\(hasMuxed) skipMuxed=\(skipMuxed) firstAdaptiveURL=\(firstAdaptiveURL)"
        )

        // 1. HLS manifest — best quality, native AVPlayer ABR, alternate audio renditions
        if let hlsURL = info.hlsURL {
            playerLog.notice("[\(label)] Trying HLS")
            if await attemptURL(hlsURL, for: video, info: info, attempt: attempt.using(.hls)) { return true }
            playerLog.notice("[\(label)] HLS failed — trying adaptive composition")
        }

        // 2. Adaptive composition — video-only + audio-only; avoids muxed CDN pot restrictions
        if let videoURL = qualityCapVideoURL(from: info.formats),
            let audioURL = info.bestAdaptiveAudioURL
        {
            // Guard: if every adaptive video URL is SABR (c=TVHTML5), AVURLAsset.loadTracks
            // will stall for 60 s then return -11828 "Cannot Open". Skip composition entirely
            // and let exhaustiveRetry try the next fallback client instead.
            if info.containsSabrFormats {
                playerLog.notice(
                    "[\(label)] All adaptive video URLs are SABR (c=TVHTML5) — skipping loadTracks stall, falling through"
                )
                // Guard: if every adaptive video URL has rqh=1, AVURLAsset.loadTracks stalls
                // for ~8 s on the CDN's byte-range probe because rqh=1 requires CDN auth that
                // URLSession cannot provide (same class of stall as SABR but shorter timeout).
                // Skip composition and fall through.
            } else if info.containsRqhAdaptiveFormats {
                // Some clients are exempt from CDN rqh=1 enforcement (ANDROID_VR: no
                // GVS_PO_TOKEN_POLICY defined for it per yt-dlp source).
                if attempt.profile.exemptFromRqh {
                    playerLog.notice(
                        "[\(label)] rqh=1 but ANDROID_VR exempt — attempting adaptive composition"
                    )
                    if await attemptComposition(
                        videoURL: videoURL, audioURL: audioURL,
                        for: video, info: info, attempt: attempt.using(.composition))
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
                    for: video, info: info, attempt: attempt.using(.composition))
                {
                    return true
                }
                // A background prefetch may have stored an HLS URL in the cache while adaptive
                // was running (confirmed in logs: hls=true stored mid-retry for LSMQ3U1Thzw).
                // Check before falling through to muxed — HLS gives us multi-audio track support.
                let freshCachedInfo = await preloadCache.consume(videoId: video.id).playerInfo
                if let freshCachedInfo, let freshHLSURL = freshCachedInfo.hlsURL, freshHLSURL != info.hlsURL {
                    playerLog.notice("[\(label)] HLS URL appeared in cache after adaptive failed — trying HLS")
                    if await attemptURL(
                        freshHLSURL, for: video, info: freshCachedInfo,
                        attempt: attempt.lateHLS)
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
                    "[\(label)] muxed candidate: itag=\(muxedItag) bitrate=\(muxedBitrate) url=\(muxedURL.logDescription)"
                )
                if await attemptURL(muxedURL, for: video, info: info, attempt: attempt.using(.muxed)) { return true }
                playerLog.notice("[\(label)] Muxed failed — no more alternatives for this client")
            }
        }

        return false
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
    /// The screen is the app's window scene's (tvOS has one); with no scene, 2160.
    static func displayMaxVideoHeight() -> Int {
        let screen = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen }.first
        guard let bounds = screen?.nativeBounds else { return 2160 }
        return Int(min(bounds.width, bounds.height))
    }
}
