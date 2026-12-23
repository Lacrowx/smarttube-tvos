import AVFoundation
import SmartTubeCore
import os

private let audioOnlyLog = AppLogger(category: "AudioOnly")

/// The stream of an audio-only item.
struct AudioOnlyStream {
    let url: URL
    /// Serves a rendition of YouTube's HLS stream (the asset holds it weakly).
    let proxy: YTHLSProxyLoader?
    /// Serves a file AVPlayer can't load itself.
    var server: IPv4StreamServer?
}

// MARK: - Audio-Only Playback Mode

extension PlaybackViewModel {

    /// Toggles audio-only mode on the **currently playing video** immediately.
    /// - Turning ON: overlay appears immediately; attempts to swap to an audio-only
    ///   stream in the background. If the swap fails, the overlay stays visible with
    ///   HLS audio playing underneath — the setting is NOT reverted.
    /// - Turning OFF: overlay hides; back to the video only if an audio-only stream was
    ///   successfully loaded (`PlaybackRoute.audioOnly`).
    /// The caller is responsible for persisting `store.settings.audioOnlyMode`.
    @MainActor
    func toggleAudioOnlyLive() {
        let savedTime = currentTime
        isAudioOnlyMode.toggle()
        settings.audioOnlyMode = isAudioOnlyMode

        if isAudioOnlyMode {
            // Overlay shows immediately via isAudioOnlyMode = true.
            // Attempt stream swap in background; failure does NOT revert the overlay.
            session.run(.audioOnly) { [weak self, load = session] in
                guard let self else { return }
                await self.loadAudioOnlyItemIfEnabled(for: load, seekTo: savedTime, liveToggle: true)
            }
        } else {
            session.work[.audioOnly]?.cancel()
            // Only go back if we actually swapped to an audio-only stream;
            // otherwise the video is still playing.
            if route?.audioOnly == true {
                route?.audioOnly = false
                returnToVideo(of: session, at: savedTime)
            }
        }
    }

    /// Entry point called from `loadAsync()` only when `isAudioOnlyMode == true`
    /// and `playerInfo` is already populated by the normal fetch.
    ///
    /// The existing HLS item is already loaded when this runs. If every audio-only
    /// attempt fails the HLS item remains active — the user gets video silently.
    /// - Parameter liveToggle: When `true` (called from `toggleAudioOnlyLive`), audio
    ///   load failures do NOT revert `isAudioOnlyMode` — the overlay stays visible with
    ///   HLS audio playing underneath. When `false` (new video load), failures silently
    ///   fall back to HLS and reset the flag.
    func loadAudioOnlyItemIfEnabled(
        for load: PlaybackSession, seekTo seekTime: TimeInterval = 0, liveToggle: Bool = false
    ) async {
        guard isAudioOnlyMode else { return }
        guard let info = load.playerInfo else { return }

        // Live streams have no adaptive audio-only URL. Leave HLS path untouched.
        guard !info.video.isLive else {
            audioOnlyLog.notice("Audio-only: skipped for live stream id=\(info.video.id)")
            return
        }

        // Which language to play is known once the video's tracks are.
        await load.audio.tracksTask?.value
        guard swapsToAudio(for: load) else { return }

        // The local server has the sound as a stream of its own.
        if let server = load.stream?.helper as? TrackServer,
            let url = server.audioPlaylist(in: load.audio.selectedAudioTrack?.languageCode)
        {
            let stream = AudioOnlyStream(url: url, proxy: nil)
            if await tryLoadAudio(
                AVURLAsset(url: url), of: stream, for: load, seekTo: seekTime, liveToggle: liveToggle)
            {
                return
            }
            guard swapsToAudio(for: load) else { return }
        }

        // Attempt 1: the playing HLS stream's audio rendition, which starts within seconds. The
        // adaptive audio file below takes about a minute per 20 minutes of video to open.
        if let hls = load.stream?.hls, let manifest = hls.servedPlaylist,
            let url = hlsAudioRenditionURL(in: manifest, for: load.audio.selectedAudioTrack),
            let (asset, proxy) = hls.policy.makeAudioRenditionAsset(
                url: url, segmentServer: load.stream?.ipv4Server)
        {
            let stream = AudioOnlyStream(url: url, proxy: proxy)
            if await tryLoadAudio(asset, of: stream, for: load, seekTo: seekTime, liveToggle: liveToggle) { return }
            guard swapsToAudio(for: load) else { return }
            load.logStep("Audio-only: HLS audio rendition failed, trying the adaptive audio URL")
        }

        // Attempt 2: iOS client URL (already in memory, zero extra network cost).
        if let url = audioOnlyURL(in: info) {
            let success = await tryLoadAudioURL(
                url, userAgent: InnerTubeClients.iOS.userAgent, for: load, seekTo: seekTime, liveToggle: liveToggle)
            if success { return }
            guard swapsToAudio(for: load) else { return }
            load.logStep("Audio-only: iOS client URL failed, retrying with android_vr")
        }

        // Attempt 3: android_vr client — no PO Token required for unauthenticated users.
        await retryAudioOnlyWithAndroidVR(for: load, seekTo: seekTime, liveToggle: liveToggle)
    }

    private func audioOnlyURL(in info: PlayerInfo) -> URL? {
        info.bestAdaptiveAudioFormat(upToChannels: 2, preferredLanguage: settings.preferredAudioLanguage)?.url
    }

    /// Whether the load's swap to audio may still go on: no other load came, and
    /// audio-only is still on. Opening the audio file can take minutes.
    private func swapsToAudio(for load: PlaybackSession) -> Bool {
        !Task.isCancelled && isAudioOnlyMode
    }

    /// Builds an `AVURLAsset` for the given audio URL, checks playability, and replaces
    /// the current player item. Returns `true` on success.
    private func tryLoadAudioURL(
        _ url: URL, userAgent: String, for load: PlaybackSession, seekTo seekTime: TimeInterval = 0,
        liveToggle: Bool = false
    ) async -> Bool {
        let headers = StreamHeaders(userAgent: userAgent)
        let server = await routeContext.streamServer(for: url, headers: headers)
        return await tryLoadAudio(
            AVURLAsset(url: server?.address(of: url) ?? url, options: headers.assetOptions),
            of: AudioOnlyStream(url: url, proxy: nil, server: server), for: load, seekTo: seekTime,
            liveToggle: liveToggle)
    }

    /// Checks that `asset` plays and replaces the current player item with it. Returns `true` on success.
    private func tryLoadAudio(
        _ asset: AVURLAsset, of stream: AudioOnlyStream, for load: PlaybackSession, seekTo seekTime: TimeInterval,
        liveToggle: Bool
    ) async -> Bool {
        guard (try? await asset.load(.isPlayable)) == true, swapsToAudio(for: load) else { return false }

        let item = AVPlayerItem(asset: asset)
        // The video played on while the audio file opened.
        let startTime = liveToggle && load.currentTime > 0 ? load.currentTime : seekTime
        if load.route?.audioOnly != true { load.videoItemBeforeAudioOnly = player.currentItem }
        load.route?.audioOnly = true
        load.audioOnlyStream = stream
        install(item, for: load) {
            // A quality change still under way ends here: its item isn't the player's any more, or
            // would take the audio's place.
            load.work[.qualitySwitch]?.cancel()
            load.isQualityChangePending = false
        } then: { [weak self] in
            self?.audioItem(item, for: load, startedAt: startTime, liveToggle: liveToggle, became: $0)
        }

        audioOnlyLog.notice("Audio-only: loaded \(stream.url.logDescription)")
        return true
    }

    private func audioItem(
        _ item: AVPlayerItem, for load: PlaybackSession, startedAt startTime: TimeInterval, liveToggle: Bool,
        became outcome: InstallOutcome
    ) {
        switch outcome {
        case .ready:
            load.logStep("✅ [audio-only] ready")
            if startTime > 0 { seek(to: startTime) }
            if load.isPlaying { player.rate = Float(effectivePlaybackSpeed) }
            load.audio.loadAudioTracks(from: item)
            load.isLoading = false
        case .failed, .timedOut:
            logFailure(outcome, label: "audio-only", in: load)
            audioOnlyItemFailed(of: load, startedAt: startTime, liveToggle: liveToggle)
        case .superseded:
            break
        }
    }

    /// The audio-only item failed: back to the video's stream where audio stopped, or at
    /// `startTime` when it never played.
    func audioOnlyItemFailed(of load: PlaybackSession, startedAt startTime: TimeInterval, liveToggle: Bool) {
        load.route?.audioOnly = false
        // Only reset isAudioOnlyMode when this is NOT a live toggle.
        // On liveToggle, the overlay stays visible with HLS audio underneath.
        if !liveToggle {
            isAudioOnlyMode = false
        }
        // The audio item replaced the video's: back to that where audio stopped, as
        // turning audio-only off does.
        returnToVideo(of: load, at: load.currentTime > 0 ? load.currentTime : startTime)
    }

    /// Puts the video's own item back in place of the audio item, at `time`: whatever route
    /// played it (another source's streams, VP9 or AV1 have no HLS to reload), at its quality.
    /// Only without that item (it failed) does YouTube's HLS stream reload, or the whole video
    /// when it has none. An item replaced before it was ready still has to end the load and leave
    /// its fast-start quality.
    private func returnToVideo(of load: PlaybackSession, at time: TimeInterval) {
        load.audioOnlyStream = nil
        guard let videoItem = load.videoItemBeforeAudioOnly,
            environment.itemStatuses.status(of: videoItem) != .failed
        else {
            if load.isLoading || load.playerInfo?.hlsURL == nil {
                load.startsPaused = !load.isLoading && !load.isPlaying
                load.savedPositionToRestore = time
                load.run(.retry) { [route = load.route] in
                    await self.reloadInPlace(for: load, trying: LoadStage.reload(after: route))
                }
            } else {
                let quality = load.quality.effectiveQuality(preferred: settings.preferredQuality)
                reloadHLS(of: load, in: quality, upTo: quality.maxHeight, seekTo: time)
            }
            return
        }
        load.videoItemBeforeAudioOnly = nil
        guard awaitsQualityRamp(videoItem) else {
            putBack(videoItem, at: time, playing: load.isPlaying)
            load.audio.loadAudioTracks(from: videoItem)
            return
        }
        load.savedPositionToRestore = time
        let label = load.route?.description ?? ""
        install(videoItem, for: load) { [weak self] in
            self?.regularItem(videoItem, for: load, label: label, became: $0)
        }
        if load.isPlaying { player.rate = Float(effectivePlaybackSpeed) }
    }

    /// Fetches player info with the android_vr client and retries loading the audio URL.
    /// Falls back to the existing HLS item (already in player) on any failure.
    private func retryAudioOnlyWithAndroidVR(
        for load: PlaybackSession, seekTo seekTime: TimeInterval = 0, liveToggle: Bool = false
    ) async {
        // Every extra player request from a blocked network can extend the block.
        let networkBlocked = await preloadCache.isPausedForNetworkBlock
        if load.signedInWithoutHLS || networkBlocked {
            audioOnlyLog.notice("Audio-only: blocked network — not asking android_vr")
        } else {
            do {
                let vrInfo = try await api.fetchPlayerInfo(videoId: load.video.id, client: .androidVR)
                if let url = audioOnlyURL(in: vrInfo), swapsToAudio(for: load) {
                    let success = await tryLoadAudioURL(
                        url, userAgent: InnerTubeClients.AndroidVR.userAgent, for: load, seekTo: seekTime,
                        liveToggle: liveToggle)
                    if success { return }
                }
            } catch {
                audioOnlyLog.error("Audio-only: android_vr fetch failed: \(error)")
            }
        }
        // Another video, or audio-only turned off meanwhile: its state isn't this swap's to change.
        guard swapsToAudio(for: load) else { return }

        // Both attempts failed.
        load.route?.audioOnly = false
        if liveToggle {
            // Live toggle: keep overlay showing with HLS audio underneath.
            // Don't reset isAudioOnlyMode — the user's preference stays.
            load.logStep("Audio-only: all attempts failed (live toggle) — overlay stays, HLS audio continues")
        } else {
            // New video load: silently fall back to HLS video.
            load.logStep("Audio-only: all attempts failed, falling back to HLS")
            isAudioOnlyMode = false
        }
    }
}
