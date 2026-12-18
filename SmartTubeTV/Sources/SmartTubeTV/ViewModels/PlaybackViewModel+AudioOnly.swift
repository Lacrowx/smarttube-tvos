import AVFoundation
import SmartTubeCore
import os

private let audioOnlyLog = AppLogger(category: "AudioOnly")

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
            _ = loadBoundTask { [weak self] in
                guard let self else { return }
                await self.loadAudioOnlyItemIfEnabled(seekTo: savedTime, liveToggle: true)
            }
        } else {
            // Only go back if we actually swapped to an audio-only stream;
            // otherwise the video is still playing.
            if route?.audioOnly == true {
                route?.audioOnly = false
                _ = loadBoundTask { [weak self] in
                    await self?.returnToVideo(at: savedTime)
                }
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
    func loadAudioOnlyItemIfEnabled(seekTo seekTime: TimeInterval = 0, liveToggle: Bool = false) async {
        guard isAudioOnlyMode else { return }
        guard let info = playerInfo, let video = currentVideo else { return }

        // Live streams have no adaptive audio-only URL. Leave HLS path untouched.
        guard !info.video.isLive else {
            audioOnlyLog.notice("Audio-only: skipped for live stream id=\(info.video.id)")
            return
        }

        // Attempt 1: the playing HLS stream's audio rendition, which starts within seconds. The
        // adaptive audio file below takes about a minute per 20 minutes of video to open.
        if let manifest = qualityManager.currentHLSMultivariantManifest,
            let url = hlsAudioRenditionURL(in: manifest, for: selectedAudioTrack),
            let asset = qualityManager.makeHLSAudioRenditionAsset(url: url)
        {
            if await tryLoadAudio(asset, url: url, for: video, seekTo: seekTime, liveToggle: liveToggle) { return }
            guard swapsToAudio(for: video) else { return }
            logStep("Audio-only: HLS audio rendition failed, trying the adaptive audio URL")
        }

        // Attempt 2: iOS client URL (already in memory, zero extra network cost).
        if let url = info.bestAdaptiveAudioURL {
            let success = await tryLoadAudioURL(
                url, userAgent: InnerTubeClients.iOS.userAgent, for: video, seekTo: seekTime, liveToggle: liveToggle)
            if success { return }
            guard swapsToAudio(for: video) else { return }
            logStep("Audio-only: iOS client URL failed, retrying with android_vr")
        }

        // Attempt 3: android_vr client — no PO Token required for unauthenticated users.
        await retryAudioOnlyWithAndroidVR(video: video, seekTo: seekTime, liveToggle: liveToggle)
    }

    /// Whether the swap to audio for `video` may still go on: no other video or load came, and
    /// audio-only is still on. Opening the audio file can take minutes.
    private func swapsToAudio(for video: Video) -> Bool {
        isCurrentLoad(video) && isAudioOnlyMode
    }

    /// Builds an `AVURLAsset` for the given audio URL, checks playability, and replaces
    /// the current player item. Returns `true` on success.
    private func tryLoadAudioURL(
        _ url: URL, userAgent: String, for video: Video, seekTo seekTime: TimeInterval = 0, liveToggle: Bool = false
    ) async -> Bool {
        let opts: [String: Any] = [
            "AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": userAgent]
        ]
        return await tryLoadAudio(
            AVURLAsset(url: url, options: opts), url: url, for: video, seekTo: seekTime, liveToggle: liveToggle)
    }

    /// Checks that `asset` plays and replaces the current player item with it. Returns `true` on success.
    private func tryLoadAudio(
        _ asset: AVURLAsset, url: URL, for video: Video, seekTo seekTime: TimeInterval, liveToggle: Bool
    ) async -> Bool {
        guard (try? await asset.load(.isPlayable)) == true, swapsToAudio(for: video) else { return false }

        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .spectral

        // Set up an item observer before replacing the current item, matching the
        // pattern used by every other load path. Without this the audio item's
        // .failed status is never observed, causing silent playback stalls.
        // Replace the current item BEFORE setting up the observer.
        if route?.audioOnly != true { session.videoItemBeforeAudioOnly = player.currentItem }
        route?.audioOnly = true
        session.audioOnlyStreamURL = url
        stage.replaceCurrentItem(with: item)
        itemObserverTask?.cancel()
        itemObserverTask = loadBoundTask { [weak self, environment = self.environment] in
            for await status in environment.statusStream(of: item) {
                guard let self, item === self.player.currentItem, self.isCurrentLoad(video) else { return }
                switch status {
                case .readyToPlay:
                    audioOnlyLog.notice(
                        "[benchmark] readyToPlay — audio-only — videoId=\(self.currentVideo?.id ?? "nil") title=\(self.currentVideo?.title ?? "nil")"
                    )
                    self.logStep("✅ Audio-only AVPlayerItem readyToPlay")
                    if seekTime > 0 { self.seek(to: seekTime) }
                    self.player.rate = Float(self.effectivePlaybackSpeed)
                    self.isPlaying = true
                    self.loadAudioTracks(from: item)
                    // Dismiss the spinner — audio item is buffered and playing.
                    self.isLoading = false
                case .failed:
                    let err = item.error?.logDescription ?? "nil"
                    self.logStep("❌ Audio-only AVPlayerItem failed: \(err)", failed: true)
                    await self.audioOnlyItemFailed(startedAt: seekTime, liveToggle: liveToggle)
                case .unknown:
                    audioOnlyLog.notice("Audio-only: AVPlayerItem status unknown (loading)")
                @unknown default:
                    break
                }
            }
            // Neither ready nor failed by the deadline: handled as a failure.
            guard let self, environment.itemStatuses.status(of: item) == .unknown, item === self.player.currentItem,
                self.isCurrentLoad(video)
            else { return }
            self.logStep("❌ Audio-only AVPlayerItem not ready after \(PlaybackTuning.itemStatusTimeout)", failed: true)
            await self.audioOnlyItemFailed(startedAt: seekTime, liveToggle: liveToggle)
        }

        audioOnlyLog.notice("Audio-only: loaded \(url.logDescription)")
        return true
    }

    /// The audio-only item failed: back to the video's stream where audio stopped, or at
    /// `startTime` when it never played.
    func audioOnlyItemFailed(startedAt startTime: TimeInterval, liveToggle: Bool) async {
        route?.audioOnly = false
        // Only reset isAudioOnlyMode when this is NOT a live toggle.
        // On liveToggle, the overlay stays visible with HLS audio underneath.
        if !liveToggle {
            isAudioOnlyMode = false
        }
        // The audio item replaced the video's: back to that where audio stopped, as
        // turning audio-only off does.
        await returnToVideo(at: currentTime > 0 ? currentTime : startTime)
    }

    /// Puts the video's own item back in place of the audio item, at `time`: whatever route
    /// played it (another source's streams, VP9 or AV1 have no HLS to reload), at its quality.
    /// Only without that item (it failed) does YouTube's HLS stream reload. An item replaced
    /// before it was ready still has to end the load and leave its fast-start quality.
    private func returnToVideo(at time: TimeInterval) async {
        guard let videoItem = session.videoItemBeforeAudioOnly,
            environment.itemStatuses.status(of: videoItem) != .failed
        else {
            if isLoading {
                session.savedPositionToRestore = time
                reloadAfterPrimaryFailure(error: session.videoItemBeforeAudioOnly?.error)
            } else {
                await reloadHLSItem(seekTo: time, quality: effectiveQuality)
            }
            return
        }
        session.videoItemBeforeAudioOnly = nil
        isSwappingItem = true
        stage.replaceCurrentItem(with: videoItem)
        isSwappingItem = false
        if isPlaying { player.rate = Float(effectivePlaybackSpeed) }
        guard !awaitsQualityRamp(videoItem) else {
            session.savedPositionToRestore = time
            observeRegularItem(videoItem)
            return
        }
        if time > 0.5 { seek(to: time) }
        loadAudioTracks(from: videoItem)
    }

    /// Fetches player info with the android_vr client and retries loading the audio URL.
    /// Falls back to the existing HLS item (already in player) on any failure.
    private func retryAudioOnlyWithAndroidVR(
        video: Video, seekTo seekTime: TimeInterval = 0, liveToggle: Bool = false
    ) async {
        // Every extra player request from a blocked network can extend the block.
        let networkBlocked = await preloadCache.isPausedForNetworkBlock
        if session.blockedWithoutHLS || networkBlocked {
            audioOnlyLog.notice("Audio-only: blocked network — not asking android_vr")
        } else {
            do {
                let vrInfo = try await api.fetchPlayerInfoAndroidVR(videoId: video.id)
                if let url = vrInfo.bestAdaptiveAudioURL, swapsToAudio(for: video) {
                    let success = await tryLoadAudioURL(
                        url, userAgent: InnerTubeClients.AndroidVR.userAgent, for: video, seekTo: seekTime,
                        liveToggle: liveToggle)
                    if success { return }
                }
            } catch {
                audioOnlyLog.error("Audio-only: android_vr fetch failed: \(error)")
            }
        }
        // Another video, or audio-only turned off meanwhile: its state isn't this swap's to change.
        guard swapsToAudio(for: video) else { return }

        // Both attempts failed.
        route?.audioOnly = false
        if liveToggle {
            // Live toggle: keep overlay showing with HLS audio underneath.
            // Don't reset isAudioOnlyMode — the user's preference stays.
            logStep("Audio-only: all attempts failed (live toggle) — overlay stays, HLS audio continues")
        } else {
            // New video load: silently fall back to HLS video.
            logStep("Audio-only: all attempts failed, falling back to HLS")
            isAudioOnlyMode = false
        }
    }
}
