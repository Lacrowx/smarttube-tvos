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
        let failure = await runCascade(for: load)
        // A reload that took over still shows this load: its spinner and error are that one's now.
        guard let failure, !Task.isCancelled else { return }
        load.error = failure
        load.isLoading = false
    }

    /// Returns why no client's stream plays; nil when one does, or when the task was cancelled.
    private func runCascade(for load: PlaybackSession) async -> (any Error)? {
        let deadline = environment.clock.now() + fallbackCascadeDeadline
        var pass = 1
        passes: while !Task.isCancelled {
            load.retryAttempts = pass
            load.isLoading = true
            load.retryStatusMessage = FallbackCascade.statusMessage(pass: pass)
            load.logStep("Fallback pass \(pass)/\(FallbackCascade.maxPasses) for \(load.video.id)")
            if pass > 1 { load.forgetVisionOSAnswer() }
            // Evict the stale cache entry so each pass gets fresh signed URLs.
            await preloadCache.invalidatePlayerInfo(for: load.video.id)

            var sawNetworkError = false
            for source in FallbackCascade.sources where !load.refusedSources.contains(source) {
                guard !Task.isCancelled else { return nil }
                if source.profile.reusesLoadAnswer, load.visionOSStreamsFailed { continue }
                do {
                    if try await playFallbackSource(source, for: load, pass: pass) { return nil }
                } catch {
                    guard !Task.isCancelled else { return nil }
                    // VisionOS is refused more often than iOS (compare the VP9/AV1 path).
                    let blocksOnlyVisionOS = source == .visionOS && load.answerSource == .iOS
                    if FallbackCascade.stopsCascade(error), !blocksOnlyVisionOS {
                        load.logStep(
                            "❌ blocked network reported by \(String(describing: source)) — \(error)", failed: true)
                        await stopRequestsAfterBlock(of: load)
                        return await playWithTVSignIn(load, as: .tvSignIn) ? nil : error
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
        guard !Task.isCancelled else { return nil }
        if await playWithTVSignIn(load, as: .tvSignInAsLastResort) { return nil }
        if await playSABR(for: load) { return nil }
        guard !Task.isCancelled else { return nil }
        load.logStep("❌ All fallback clients failed for \(load.video.id)", failed: true)
        return APIError.unavailable(String(localized: "Unable to play this video"))
    }

    /// Asks one fallback client for the video and tries to play its answer. Returns whether a
    /// stream started; throws the client's request error.
    private func playFallbackSource(_ source: FallbackSource, for load: PlaybackSession, pass: Int) async throws -> Bool
    {
        let profile = source.profile
        let info =
            profile.reusesLoadAnswer
            ? try await visionOSInfo(for: load).get()
            : try await api.fetchPlayerInfo(videoId: load.video.id, client: profile.client)
        if profile.cacheable { await preloadCache.store(playerInfo: info, for: load.video.id) }
        let attempt = StreamAttempt(source, .cascade(pass: pass))
        guard profile.playsProgressiveFile else {
            return await playStreams(of: info, attempt, progressive: false, for: load)
        }
        guard info.bestMuxedDownloadURL != nil, !Task.isCancelled else { return false }
        load.retryStatusMessage = String(localized: "Using fallback stream\u{2026}")
        guard await playStreams(of: info, attempt, progressive: true, for: load) else { return false }
        // The progressive file is low quality: try AndroidVR again in the background.
        load.run(.upgrade) { [weak self] in
            await self?.backgroundQualityUpgrade(for: load)
        }
        return true
    }

    /// Some videos' HLS playlists name audio that YouTube's server doesn't have, whichever client
    /// asks. The TV sign-in gets the files themselves. Returns whether a stream started.
    private func playWithTVSignIn(_ load: PlaybackSession, as source: LoadAnswer.Source) async -> Bool {
        guard !load.signedInWithoutHLS, let info = await adaptivePlayerInfoWithTVSignIn(for: load),
            !Task.isCancelled
        else { return false }
        load.logStep("No client's stream plays — trying the TV sign-in's files")
        apply(LoadAnswer(info: info, source: source), to: load)
        return await tryTVPreferredCodecPlayback(for: load)
    }

    /// YouTube's own way of streaming, which needs no address for a file: the last one left. Clients whose stream
    /// failed while it played come last. Returns whether a stream started.
    func playSABR(for load: PlaybackSession) async -> Bool {
        let failed = load.sabrSourcesFailedMidPlay
        let deadline = environment.clock.now() + PlaybackTuning.sabrDeadline
        let sources = FallbackCascade.sabrSources
        let sound = sabrSurroundSound(for: load)
        defer { sound?.cancel() }
        let others = sources.filter { !failed.contains($0) }
        if await playSABR(from: others, with: sound, until: deadline, for: load) { return true }
        return await playSABR(from: sources.filter(failed.contains), with: sound, until: deadline, for: load)
    }

    /// A client without the language picked in Settings has to wait for those that may have it, but gets its turn
    /// even when they took all the time.
    private func playSABR(
        from sources: [FallbackSource], with sound: SABRSurroundSound?, until deadline: ContinuousClock.Instant,
        for load: PlaybackSession
    ) async -> Bool {
        var inOtherLanguages: [(source: FallbackSource, info: PlayerInfo)] = []
        for source in sources where !Task.isCancelled {
            guard environment.clock.now() < deadline else {
                load.logStep("❌ out of time for SABR streams", failed: true)
                break
            }
            do {
                let info = try await api.fetchSABRInfo(videoId: load.video.id, client: source.profile.client)
                guard !info.lacksAudio(in: settings.preferredAudioLanguage) else {
                    load.logStep(
                        "[\(source.profile.name)/SABR] not in the preferred language — asking the others first")
                    inOtherLanguages.append((source, info))
                    continue
                }
                if await playSABR(info, from: source, with: sound, for: load) { return true }
            } catch {
                load.logStep("[\(source.profile.name)/SABR] player request failed: \(error)")
            }
        }
        for (index, answer) in inOtherLanguages.enumerated() where !Task.isCancelled {
            guard index == 0 || environment.clock.now() < deadline else { break }
            if await playSABR(answer.info, from: answer.source, with: sound, for: load) { return true }
        }
        return false
    }

    /// Plays one client's stream with the surround sound, or with its own when that doesn't start.
    private func playSABR(
        _ info: PlayerInfo, from source: FallbackSource, with sound: SABRSurroundSound?, for load: PlaybackSession
    ) async -> Bool {
        let sound = load.refusesSurroundSound ? nil : sound
        func plan(with sound: SABRSurroundSound?) -> StreamPlan {
            StreamPlan(
                sabr: info, source, codecs: tvCodecPlaybackOrder, conditions: planConditions(for: load),
                surroundSound: sound)
        }
        if await play(plan(with: sound), for: load) { return true }
        guard let sound, sound.isInUse, !Task.isCancelled else { return false }
        load.logStep("[surround] the stream with it didn't start — playing stereo")
        load.refusesSurroundSound = true
        return await play(plan(with: nil), for: load)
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
            let vrInfo = try await api.fetchPlayerInfo(videoId: load.video.id, client: .androidVR)
            guard !Task.isCancelled else { return }
            let vrPos = load.currentTime
            if vrPos > 0.5 { load.savedPositionToRestore = vrPos }
            let progressive = player.currentItem
            load.progressiveStream = load.stream
            defer { load.progressiveStream = nil }
            // Keeps the position while the new item loads.
            let hold = beginPositionHold()
            defer { load.endPositionHold(hold) }
            load.startsPaused = !load.playsAfterQualityChange
            if await playStreams(
                of: vrInfo, StreamAttempt(.androidVR, .upgrade), progressive: false, for: load)
            {
                load.logStep("[upgrade] ✅ quality upgrade via AndroidVR adaptive complete")
                return
            }
            load.savedPositionToRestore = nil
            load.startsPaused = false
            restoreProgressiveItem(progressive, for: load)
            let files = PlaybackQualityManager.deduplicatedVideoFormats(vrInfo.formats)
            guard !Task.isCancelled, !files.isEmpty else { return }
            // They stay in the menu, so picking one can try again.
            load.playerInfo = vrInfo
            load.quality.availableFormats = load.quality.richerMenu(files)
            load.logStep(
                "[upgrade] AndroidVR adaptive failed — \(load.quality.availableFormats.count) formats in the menu")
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
        let time = progressive.currentTime()
        let position = time.isNumeric ? time.seconds : load.currentTime
        load.logStep("[upgrade] back to the progressive file at \(Int(position))s")
        load.stream = load.progressiveStream
        // Stopped or suspended meanwhile: the player resumes it, if at all.
        putBack(progressive, at: position, playing: !Task.isCancelled && load.playsAfterQualityChange)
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
