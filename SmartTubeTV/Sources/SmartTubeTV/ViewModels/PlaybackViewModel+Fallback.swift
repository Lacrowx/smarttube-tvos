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
    /// One pass asks the clients in `FallbackCascade.sources` order; the first stream that plays ends the cascade.
    ///
    /// The first pass reuses the VisionOS answer this load already has (the stand-in for an
    /// iOS answer without URLs, or the VP9/AV1 path's); a later pass asks again for fresh URLs.
    func exhaustiveRetry(for load: PlaybackSession, originalError: Error?) async {
        let deadline = environment.clock.now() + fallbackCascadeDeadline
        var pass = 1
        passes: while true {
            guard isCurrentLoad(load) else { return }
            load.retryAttempts = pass
            load.isLoading = true
            load.retryStatusMessage = FallbackCascade.statusMessage(pass: pass)
            load.logStep("Fallback pass \(pass)/\(FallbackCascade.maxPasses) for \(load.video.id)")

            // Evict the stale cache entry so each pass gets fresh signed URLs.
            await preloadCache.invalidatePlayerInfo(for: load.video.id)
            guard isCurrentLoad(load) else { return }
            if pass > 1 { load.forgetVisionOSAnswer() }

            var sawNetworkError = false
            for source in FallbackCascade.sources where !load.refusedSources.contains(source) {
                guard isCurrentLoad(load) else { return }
                do {
                    if try await playFallbackSource(source, for: load, pass: pass) { return }
                } catch {
                    guard isCurrentLoad(load) else { return }
                    // VisionOS is refused more often than iOS (compare the VP9/AV1 path).
                    let blocksOnlyVisionOS = source == .visionOS && load.iOSAnswered
                    if FallbackCascade.stopsCascade(error), !blocksOnlyVisionOS {
                        load.logStep(
                            "❌ blocked network reported by \(String(describing: source)) — \(error)", failed: true)
                        load.error = error
                        load.isLoading = false
                        return
                    }
                    if FallbackCascade.isNetworkError(error) { sawNetworkError = true }
                    load.logStep("[\(String(describing: source))] player request failed: \(error)")
                }
                guard environment.clock.now() < deadline else {
                    load.logStep("❌ fallback cascade out of time after \(String(describing: source))", failed: true)
                    break passes
                }
            }

            guard FallbackCascade.runsAnotherPass(after: pass, sawNetworkError: sawNetworkError) else { break }
            pass += 1
        }

        guard isCurrentLoad(load) else { return }
        load.logStep("❌ All fallback clients failed for \(load.video.id)", failed: true)
        load.error = APIError.unavailable(String(localized: "Unable to play this video"))
        load.isLoading = false
    }

    /// Asks one fallback client for the video and tries to play its answer. Returns whether a
    /// stream started; throws the client's request error.
    private func playFallbackSource(_ source: FallbackSource, for load: PlaybackSession, pass: Int) async throws -> Bool
    {
        let profile = source.profile
        let info =
            profile.reusesLoadAnswer
            ? try await visionOSInfo(for: load).get() : try await profile.fetch(api, load.video.id)
        if profile.cacheable { await preloadCache.store(playerInfo: info, for: load.video.id) }
        let attempt = StreamAttempt(source, .cascade(pass: pass))
        guard profile.playsProgressiveFile else {
            return await tryAllStreams(for: load, info: info, attempt: attempt, skipMuxed: true)
        }
        guard info.bestMuxedDownloadURL != nil, isCurrentLoad(load) else { return false }
        load.retryStatusMessage = String(localized: "Using fallback stream\u{2026}")
        guard await tryAllStreams(for: load, info: info, attempt: attempt) else { return false }
        guard isCurrentLoad(load) else { return true }
        // The progressive file is low quality: try AndroidVR again in the background.
        load.backgroundUpgradeTask?.cancel()
        load.backgroundUpgradeTask = load.run { [weak self] in
            await self?.backgroundQualityUpgrade(for: load)
        }
        return true
    }

    // MARK: - Background upgrade

    /// Background quality upgrade after the Android progressive file (360p) started playing.
    ///
    /// Fires after `PlaybackTuning.progressiveUpgradeDelay` so the initial `readyToPlay` playback is
    /// already running, then asks AndroidVR again (`upgradeToAdaptive`).
    func backgroundQualityUpgrade(for load: PlaybackSession) async {
        // Stabilisation delay — let readyToPlay fire and playback begin before replacing the item.
        await environment.clock.sleep(PlaybackTuning.progressiveUpgradeDelay)
        guard isCurrentLoad(load) else {
            playerLog.notice("[VR→HLS/upgrade] video changed — cancelling quality upgrade")
            return
        }
        await upgradeToAdaptive(for: load)
    }

    /// Replaces the progressive file with AndroidVR's adaptive streams at the current position.
    /// On failure the progressive file plays on, back where it was: no error shown to the user.
    func upgradeToAdaptive(for load: PlaybackSession) async {
        // Try AndroidVR adaptive (CDN-exempt rqh=1, no HLS needed).
        // Useful when muxed (360p) is playing and AndroidVR can deliver 1080p+ via adaptive
        // composition. The 2s loadTracks timeout applies — if CDN stalls we bail quickly.
        do {
            let vrInfo = try await api.fetchPlayerInfoAndroidVR(videoId: load.video.id)
            guard isCurrentLoad(load) else { return }
            let vrPos = load.currentTime
            if vrPos > 0.5 { load.savedPositionToRestore = vrPos }
            let progressive = player.currentItem
            // Keeps the position while the new item loads.
            let hold = beginPositionHold()
            defer { load.endPositionHold(hold) }
            if await tryAllStreams(
                for: load, info: vrInfo, attempt: StreamAttempt(.androidVR, .upgrade), skipMuxed: true)
            {
                load.logStep("[upgrade] ✅ quality upgrade via AndroidVR adaptive complete")
                return
            }
            load.savedPositionToRestore = nil
            restoreProgressiveItem(progressive, for: load)
            // The picker keeps AndroidVR's list so a quality tap can retry.
            load.logStep(
                "[upgrade] AndroidVR adaptive failed — \(load.quality.availableFormats.count) formats visible in picker"
            )
        } catch {
            load.logStep("[upgrade] AndroidVR fetch failed: \(error)")
        }

        playerLog.notice("[upgrade] no quality upgrade available — staying on muxed stream")
    }

    /// A failed attempt replaced the progressive file's item before its own was ready: puts the
    /// progressive item back where it stopped, unless another load or the player's closing came
    /// meanwhile.
    func restoreProgressiveItem(_ progressive: AVPlayerItem?, for load: PlaybackSession) {
        guard let progressive, player.currentItem !== progressive, load === session, !isClosed else { return }
        let position = progressive.currentTime().seconds
        load.logStep("[upgrade] back to the progressive file at \(Int(position))s")
        // Stopped or suspended meanwhile: the player resumes it, if at all.
        putBack(progressive, at: position, playing: !Task.isCancelled && load.playsAfterQualityChange)
    }

    /// Kept for the `PlaybackQualityManagerDelegate` protocol.
    /// Quality-switch 403 errors start a fresh fallback cascade.
    func retryWith403Recovery(for load: PlaybackSession, originalError: Error?) async {
        guard isCurrentLoad(load) else { return }
        load.logStep("403 recovery (quality switch) — exhaustive retry for \(load.video.id)")
        // Without a seek target the new item would start at t=0.
        let pos = load.currentTime
        if pos > 0 {
            load.savedPositionToRestore = pos
        }
        load.retryAttempts = 0
        // The VisionOS answer's URLs may be what failed.
        load.forgetVisionOSAnswer()
        await exhaustiveRetry(for: load, originalError: originalError)
    }

    // MARK: - Stream Exhaustion

    /// Returns true if a stream plays. `skipMuxed` lets the caller try better clients before the 360p last resort.
    func tryAllStreams(
        for load: PlaybackSession, info: PlayerInfo, attempt: StreamAttempt,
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

        if let hlsURL = info.hlsURL {
            playerLog.notice("[\(label)] Trying HLS")
            if await attemptURL(hlsURL, for: load, info: info, attempt: attempt.using(.hls)) { return true }
            playerLog.notice("[\(label)] HLS failed — trying adaptive composition")
        }

        // Composition avoids muxed CDN pot restrictions.
        if let videoURL = qualityCapVideoURL(from: info.formats),
            let audioURL = info.bestAdaptiveAudioURL
        {
            // Guard: if every adaptive video URL is SABR (c=TVHTML5), AVURLAsset.loadTracks
            // will stall for 60 s then return -11828 "Cannot Open". Skip composition entirely
            // and let exhaustiveRetry try the next fallback client instead.
            if info.containsSabrFormats {
                load.logStep(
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
                        for: load, info: info, attempt: attempt.using(.composition))
                    {
                        return true
                    }
                    playerLog.notice("[\(label)] rqh=1 adaptive composition failed — falling through")
                } else {
                    load.logStep(
                        "[\(label)] All adaptive video URLs are rqh=1 — skipping 8 s loadTracks stall, falling through")
                }
            } else {
                playerLog.notice("[\(label)] Trying adaptive composition")
                if await attemptComposition(
                    videoURL: videoURL, audioURL: audioURL,
                    for: load, info: info, attempt: attempt.using(.composition))
                {
                    return true
                }
                // A background prefetch may have stored an HLS URL in the cache while adaptive
                // was running (confirmed in logs: hls=true stored mid-retry for LSMQ3U1Thzw).
                // Check before falling through to muxed — HLS gives us multi-audio track support.
                let freshCachedInfo = await preloadCache.consume(videoId: load.video.id).playerInfo
                if let freshCachedInfo, let freshHLSURL = freshCachedInfo.hlsURL, freshHLSURL != info.hlsURL {
                    load.logStep("[\(label)] HLS URL appeared in cache after adaptive failed — trying HLS")
                    if await attemptURL(
                        freshHLSURL, for: load, info: freshCachedInfo,
                        attempt: attempt.lateHLS)
                    {
                        return true
                    }
                }
                playerLog.notice("[\(label)] Adaptive composition failed — trying muxed")
            }
        }

        if !skipMuxed, let muxedURL = info.bestMuxedDownloadURL {
            // Guard: TVHTML5 SABR-protocol URLs serve binary data, not a standard MP4 container.
            // AVPlayer returns -11828 (AVFoundationErrorDomain "Cannot Open") for these.
            if muxedURL.absoluteString.contains("c=TVHTML5") {
                load.logStep("[\(label)] Skipping SABR muxed URL (c=TVHTML5) — not a playable MP4")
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
                if await attemptURL(muxedURL, for: load, info: info, attempt: attempt.using(.muxed)) { return true }
                playerLog.notice("[\(label)] Muxed failed — no more alternatives for this client")
            }
        }

        return false
    }

    // MARK: - Helpers

    /// Auto caps at the display height; H.264 is preferred because Android-client AV1 needs a pot token (HTTP 403).
    private func qualityCapVideoURL(from formats: [VideoFormat]) -> URL? {
        let maxH: Int
        if settings.preferredQuality != .auto, let h = settings.preferredQuality.maxHeight {
            maxH = h
        } else {
            maxH = Self.displayMaxVideoHeight()
        }
        return PlaybackQualityManager.selectBestVideoFormat(
            from: formats,
            preferredMaxHeight: maxH,
            preferH264: true
        )?.url
    }

    static func displayMaxVideoHeight() -> Int {
        let screen = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen }.first
        return displayMaxVideoHeight(nativeBounds: screen?.nativeBounds)
    }

    /// The shorter native dimension is the height of 16:9 content; 2160 with no scene.
    static func displayMaxVideoHeight(nativeBounds: CGRect?) -> Int {
        guard let bounds = nativeBounds else { return 2160 }
        return Int(min(bounds.width, bounds.height))
    }
}
