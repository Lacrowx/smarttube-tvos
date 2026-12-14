@preconcurrency import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Quality switch for DASH/MP4-only videos

extension PlaybackViewModel {
    /// Rebuilds the `AVMutableComposition` during a quality switch for DASH/MP4-only videos
    /// (where `hlsURL == nil`). Mirrors `attemptComposition` but does not reset `playerInfo`
    /// or `availableFormats` and does not call `launchPhase2` — this is a mid-playback swap.
    func rebuildCompositionForQuality(videoURL: URL, audioURL: URL, seekTo: TimeInterval) async {
        guard let video = currentVideo else { return }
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
                    if let box = await LoadedTracks.load(video: videoAsset, audio: audioAsset, timeout: .seconds(10)) {
                        vTracks = box.video
                        aTracks = box.audio
                        AVAssetTrackCache.shared.store(
                            videoTracks: vTracks, audioTracks: aTracks,
                            videoURL: videoURL, audioURL: audioURL)
                    } else {
                        guard isCurrentLoad(video) else { return }
                        playerLog.error(
                            "❌ [quality/DASH] loadTracks timed out after 10s — triggering 403 recovery retry")
                        await failQualityRebuild(video: video, error: nil)
                        return
                    }
                }
            }  // end cache-miss else
            // ─────────────────────────────────────────────────────────────────────────

            guard let sourceVideoTrack = vTracks.first,
                let sourceAudioTrack = aTracks.first
            else {
                guard isCurrentLoad(video) else { return }
                playerLog.error("❌ [quality/DASH] no tracks in remote assets — triggering 403 recovery retry")
                await failQualityRebuild(video: video, error: nil)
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
            // The track loads above may outlast this video's load.
            guard isCurrentLoad(video) else { return }
            session.lastAttemptedStreamURL = videoURL
            let compositeItem = AVPlayerItem(asset: composition)
            isQualityChangePending = true
            isSwappingItem = true
            player.replaceCurrentItem(with: compositeItem)
            isSwappingItem = false
            itemObserverTask?.cancel()

            for await status in compositeItem.statusStream(timeout: PlaybackTuning.itemStatusTimeout) {
                switch status {
                case .readyToPlay:
                    guard isCurrentLoad(video) else { return }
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
                    guard isCurrentLoad(video) else { return }
                    await failQualityRebuild(video: video, error: itemError)
                    return
                case .unknown:
                    continue
                @unknown default:
                    continue
                }
            }
            // Neither ready nor failed by the deadline: the switch failed.
            guard isCurrentLoad(video) else { return }
            playerLog.error("❌ [quality/DASH] item not ready after \(PlaybackTuning.itemStatusTimeout) — 403 recovery")
            await failQualityRebuild(video: video, error: AVPlayerItem.statusTimeoutError)
        } catch {
            playerLog.error("❌ [quality/DASH] composition build error: \(error) — triggering 403 recovery retry")
            guard isCurrentLoad(video) else { return }
            await failQualityRebuild(video: video, error: error)
        }
    }

    /// A DASH quality switch failed: back to Auto in the menu, then fresh stream URLs and a
    /// reload where it stopped.
    private func failQualityRebuild(video: Video, error: Error?) async {
        selectedFormat = nil
        if statsForNerdsVisible { updateStatsSnapshot() }
        await recoverFailedQualitySwitch(video: video, error: error)
    }
}
