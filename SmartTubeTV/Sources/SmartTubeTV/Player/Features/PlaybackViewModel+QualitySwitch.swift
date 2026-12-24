import AVFoundation
import SmartTubeCore

private let qualityLog = AppLogger(category: "Quality")

// MARK: - Switching the quality of the playing video

extension PlaybackViewModel {
    /// Plays the video on in `format`, or in Auto without one.
    public func selectFormat(_ format: VideoFormat?) {
        // The switch would replace the item still loading, whose readiness ends the load: the
        // spinner, the resume position and mid-play failure recovery would wait for it forever.
        guard !isLoading else {
            qualityLog.notice("[quality] selectFormat ignored: the video is still loading")
            return
        }
        let load = session
        let picked = format.map { "\($0.qualityLabel) (\($0.codecShortLabel)) \($0.width)×\($0.height)@\($0.fps)fps" }
        load.logStep("[quality] picked \(picked ?? "Auto")")
        load.work[.qualitySwitch]?.cancel()
        let quality = load.quality.pick(format)
        let height = environment.maximumHeight(for: quality)
        if load.route?.audioOnly == true {
            setQuality(upTo: height, ofVideoBehindAudioOf: load)
        } else if load.route?.capsQualityInPlace == true, let item = player.currentItem {
            // Its playlist holds every height; a reload only accepts MP4 or YouTube's HLS.
            item.capResolution(at: height)
        } else if load.playerInfo?.hlsURL != nil {
            reloadHLS(of: load, in: quality, seekTo: load.currentTime)
        } else {
            let position = load.currentTime
            load.run(.qualitySwitch) { [weak self] in
                await self?.switchFiles(of: load, to: format, upTo: height, seekTo: position)
            }
        }
        // The periodic tick may not fire while the replacement item loads.
        if statsForNerdsVisible { updateStatsSnapshot() }
    }

    /// Audio-only plays: the pick is for when the video comes back.
    private func setQuality(upTo height: Int?, ofVideoBehindAudioOf load: PlaybackSession) {
        if load.route?.capsQualityInPlace == true {
            load.videoItemBeforeAudioOnly?.capResolution(at: height)
        } else if let policy = load.stream?.hls?.policy {
            load.videoItemBeforeAudioOnly?.capQuality(at: policy.cappedHeight(requested: height))
        } else {
            // Separate files: the way back loads the picked ones.
            load.videoItemBeforeAudioOnly = nil
        }
    }

    // MARK: - An HLS stream

    /// Loads the HLS stream again, up to the lines `quality` stands for. Always the master playlist: YouTube's
    /// variant playlists have no alternate audio, so their 480p and up would be silent. Hints on the
    /// item set the quality.
    /// - Parameters:
    ///   - quality: the pick this is for, which decides what a failure leads to.
    ///   - limit: the most lines, where that is fewer.
    func reloadHLS(
        of load: PlaybackSession, in quality: AppSettings.VideoQuality, upTo limit: Int? = nil,
        seekTo time: TimeInterval
    ) {
        let height = [limit, environment.maximumHeight(for: quality)].compactMap(\.self).min()
        guard let playlist = load.playerInfo?.hlsURL else {
            qualityLog.error("[quality] no HLS stream to switch to \(quality)")
            return
        }
        let headers = hlsPolicy(of: load).headers
        guard let playing = load.stream, playing.loadsOverIPv4, playing.ipv4Server?.headers != headers else {
            // The same stream again, so what loads its segments goes on.
            return reloadHLS(of: load, in: quality, upTo: height, seekTo: time, through: load.stream?.ipv4Server)
        }
        // Its server sends another stream's headers, or serves only that stream.
        load.run(.qualitySwitch) { [weak self] in
            guard let self else { return }
            let server = await routeContext.streamServer(for: playlist, headers: headers)
            guard !Task.isCancelled else {
                server?.stop()
                return
            }
            reloadHLS(of: load, in: quality, upTo: height, seekTo: time, through: server)
        }
    }

    private func reloadHLS(
        of load: PlaybackSession, in quality: AppSettings.VideoQuality, upTo height: Int?, seekTo time: TimeInterval,
        through segmentServer: IPv4StreamServer?
    ) {
        guard let info = load.playerInfo, let playlist = info.hlsURL else { return }
        let policy = hlsPolicy(of: load)
        let (asset, proxy) = policy.makeAsset(url: playlist, segmentServer: segmentServer)
        let item = AVPlayerItem(asset: asset)
        item.capQuality(at: policy.cappedHeight(requested: height))
        let stream = PreparedStream(
            item: item, route: load.route ?? PlaybackRoute(.regular(hls: true)), info: info, url: playlist,
            formats: load.quality.availableFormats,
            hls: PreparedStream.HLS(policy: policy, variants: load.quality.hlsVariantURLs, proxy: proxy),
            helper: segmentServer)
        load.logStep("[quality] trying \(playlist.logDescription)")
        install(item, for: load, startupBuffer: 2) {
            isQualityChangePending = true
            load.lastAttemptedStreamURL = playlist
            load.stream = stream
        } then: { [weak self] in
            self?.switchedHLS(item, of: load, to: quality, seekTo: time, became: $0)
        }
    }

    /// How the load's HLS stream is played.
    private func hlsPolicy(of load: PlaybackSession) -> HLSPlaybackPolicy {
        if let policy = load.stream?.hls?.policy { return policy }
        return load.route?.source.map(routeContext.hlsPolicy) ?? .webPage
    }

    private func switchedHLS(
        _ item: AVPlayerItem, of load: PlaybackSession, to quality: AppSettings.VideoQuality,
        seekTo time: TimeInterval, became outcome: InstallOutcome
    ) {
        logFailure(outcome, label: "quality", in: load)
        switch outcome {
        case .ready:
            qualityItemDidBecomeReady(item, for: load, seekTo: time)
        case .failed(let error):
            qualityItemDidFail(of: load, error: error, quality: quality)
        case .timedOut:
            qualityItemDidFail(of: load, error: Self.refusedFiles("Quality switch timed out"), quality: quality)
        case .superseded:
            break
        }
    }

    // MARK: - Separate files

    private func switchFiles(
        of load: PlaybackSession, to format: VideoFormat?, upTo height: Int?, seekTo time: TimeInterval
    ) async {
        guard let info = load.playerInfo else { return }
        switch CompositionSwitch(
            to: format, upTo: height, in: info, codecs: environment.codecs, audioChannels: audioChannels,
            audioLanguage: settings.preferredAudioLanguage, server: load.stream?.ipv4Server)
        {
        case .files(let files):
            await compose(files, of: load, seekTo: time)
        case .stalls:
            load.logStep("[quality] the files would stall (rqh=1) — staying, back to Auto")
            load.quality.selectedFormat = nil
            load.quality.pendingQualityLabel = ""
        case .missing(let reason):
            // The progressive file plays: ask for separate files again.
            load.logStep("❌ [quality] \(reason)", failed: true)
            load.quality.selectedFormat = nil
            qualityItemDidFail(of: load, error: Self.refusedFiles(reason), quality: .auto)
        }
    }

    /// Plays `files` in place of the load's. Its answer, menu and second phase stay.
    private func compose(_ files: CompositionFiles, of load: PlaybackSession, seekTo time: TimeInterval) async {
        let label = "quality/DASH"
        load.logStep("[\(label)] composing \(files.logDescription)")
        do {
            let composition = try await files.composition(timeout: .seconds(10), cached: true, in: environment)
            let item = AVPlayerItem(asset: composition)
            let outcome = await install(item, for: load) {
                load.lastAttemptedStreamURL = files.video
                isQualityChangePending = true
            }
            switch outcome {
            case .ready:
                load.logStep("✅ [\(label)] ready")
                qualityItemDidBecomeReady(item, for: load, seekTo: time)
            case .failed, .timedOut:
                logFailure(outcome, label: label, in: load)
                recoverFailedQualitySwitch(for: load)
            case .superseded:
                return
            }
        } catch {
            guard !Task.isCancelled else { return }
            load.logStep("❌ [\(label)] \(error) — reloading", failed: true)
            recoverFailedQualitySwitch(for: load)
        }
    }

    // MARK: - What became of it

    /// A switched item is ready: goes on where the video was, if it was playing.
    func qualityItemDidBecomeReady(_ item: AVPlayerItem, for load: PlaybackSession, seekTo time: TimeInterval) {
        // Clear the quality-change freeze so the time observer resumes.
        load.isQualityChangePending = false
        // currentTime holds the preserved position or the user's seek during the load; `time` is the fallback
        let position = load.currentTime > 0 ? load.currentTime : time
        load.logStep("[quality] ready, goes on at \(Int(position))s")
        if position > 0 { seek(to: position) }
        if load.playsAfterQualityChange {
            player.rate = Float(effectivePlaybackSpeed)
            load.isPlaying = true
        } else {
            playingItem = item
        }
        load.audio.loadAudioTracks(from: item)
    }

    func qualityItemDidFail(of load: PlaybackSession, error: Error?, quality: AppSettings.VideoQuality) {
        let action = qualityRecoveryAction(
            for: (error as? NSError) ?? NSError(domain: "", code: 0), quality: quality,
            hasAppliedH264Cap: load.quality.hasAppliedH264Cap)
        switch action {
        case .retry403Recovery:
            if load.hasVideo {
                recoverFailedQualitySwitch(for: load)
            } else {
                load.isQualityChangePending = false
            }
        case .revertToAuto:
            load.logStep("[quality] back to Auto")
            load.quality.selectedFormat = nil
            reloadHLS(of: load, in: .auto, seekTo: load.currentTime)
        case .retryWithH264Cap:
            // The last try for Auto: at most 1080p, which every device decodes as H.264.
            load.logStep("[quality] Auto can't be decoded — trying 1080p at most")
            load.quality.hasAppliedH264Cap = true
            reloadHLS(of: load, in: .auto, upTo: 1080, seekTo: load.currentTime)
        case .fail(let error):
            load.isQualityChangePending = false
            load.error = error
        }
    }

    /// The error of refused addresses: fresh ones and a reload where it stopped (`.retry403Recovery`).
    private static func refusedFiles(_ reason: String) -> NSError {
        NSError(
            domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile,
            userInfo: [NSLocalizedDescriptionKey: "\(reason) — re-fetching player info"])
    }

    /// A switched item didn't play: back to Auto in the menu, then fresh stream addresses and a reload
    /// where the video stopped. The quality change ends whatever the outcome. Runs as the load's
    /// retry, so a new load, `stop()` and `suspend()` end it, and it never runs beside another.
    func recoverFailedQualitySwitch(for load: PlaybackSession) {
        load.quality.selectedFormat = nil
        if statsForNerdsVisible { updateStatsSnapshot() }
        load.startsPaused = load.isQualityChangePending ? !load.playsAfterQualityChange : !load.isPlaying
        let hold = load.positionHoldTicket
        load.run(.retry) { [weak self] in
            guard let self else { return }
            await preloadCache.invalidatePlayerInfo(for: load.video.id)
            HLSManifestCache.shared.invalidate(for: load.video.id)
            await retryWith403Recovery(for: load)
            load.endPositionHold(hold)
        }
    }

    /// Reloads the video where it stopped, through the fallback cascade.
    func retryWith403Recovery(for load: PlaybackSession) async {
        guard !Task.isCancelled else { return }
        load.logStep("403 recovery (quality switch) — exhaustive retry for \(load.video.id)")
        // Without a seek target the new item would start at t=0.
        if load.currentTime > 0 { load.savedPositionToRestore = load.currentTime }
        load.retryAttempts = 0
        // The VisionOS answer's URLs may be what failed.
        load.forgetVisionOSAnswer()
        await tryStages(LoadStage.backup, for: load)
    }
}
