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
            guard !Task.isCancelled else { return }
            load.retryAttempts = pass
            load.isLoading = true
            load.retryStatusMessage = FallbackCascade.statusMessage(pass: pass)
            load.logStep("Fallback pass \(pass)/\(FallbackCascade.maxPasses) for \(load.video.id)")

            // Evict the stale cache entry so each pass gets fresh signed URLs.
            await preloadCache.invalidatePlayerInfo(for: load.video.id)
            guard !Task.isCancelled else { return }
            if pass > 1 { load.forgetVisionOSAnswer() }

            var sawNetworkError = false
            for source in FallbackCascade.sources where !load.refusedSources.contains(source) {
                guard !Task.isCancelled else { return }
                do {
                    if try await playFallbackSource(source, for: load, pass: pass) { return }
                } catch {
                    guard !Task.isCancelled else { return }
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

        guard !Task.isCancelled else { return }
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
            return await playStreams(of: info, attempt, progressive: false, for: load)
        }
        guard info.bestMuxedDownloadURL != nil, !Task.isCancelled else { return false }
        load.retryStatusMessage = String(localized: "Using fallback stream\u{2026}")
        guard await playStreams(of: info, attempt, progressive: true, for: load) else { return false }
        guard !Task.isCancelled else { return true }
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
        guard !Task.isCancelled else {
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
            guard !Task.isCancelled else { return }
            let vrPos = load.currentTime
            if vrPos > 0.5 { load.savedPositionToRestore = vrPos }
            let progressive = player.currentItem
            // Keeps the position while the new item loads.
            let hold = beginPositionHold()
            defer { load.endPositionHold(hold) }
            if await playStreams(
                of: vrInfo, StreamAttempt(.androidVR, .upgrade), progressive: false, for: load)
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
        guard let progressive, player.currentItem !== progressive, !load.hasEnded else { return }
        let position = progressive.currentTime().seconds
        load.logStep("[upgrade] back to the progressive file at \(Int(position))s")
        // Stopped or suspended meanwhile: the player resumes it, if at all.
        putBack(progressive, at: position, playing: !Task.isCancelled && load.playsAfterQualityChange)
    }

    /// Kept for the `PlaybackQualityManagerDelegate` protocol.
    /// Quality-switch 403 errors start a fresh fallback cascade.
    func retryWith403Recovery(for load: PlaybackSession, originalError: Error?) async {
        guard !Task.isCancelled else { return }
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

    /// Plays the first stream of a client's answer that works.
    /// - Parameter progressive: also tries its 360p file, the last resort.
    func playStreams(
        of info: PlayerInfo, _ attempt: StreamAttempt, progressive: Bool, for load: PlaybackSession
    ) async -> Bool {
        await play(
            StreamPlan(info, attempt, progressive: progressive, conditions: planConditions(for: load)), for: load)
    }

    // MARK: - Helpers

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
