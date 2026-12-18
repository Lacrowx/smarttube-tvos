import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - The regular route
//
// The load's own answer played as it is (`PlaybackRoute.Stream.regular`): YouTube's HLS master
// playlist with a 360p fast start, or its progressive file. A failure reloads through
// `reloadInPlace`.

extension PlaybackViewModel {
    /// The quality cap of the fast start, until the first frame is ready.
    private static let fastStartResolution = CGSize(width: 640, height: 360)

    /// Whether `item` still has the fast start's cap: `observeRegularItem` never saw it ready.
    func awaitsQualityRamp(_ item: AVPlayerItem) -> Bool {
        item.preferredMaximumResolution == Self.fastStartResolution
    }

    /// Plays `streamURL`, the preferred stream of the load's answer `info` for `video`.
    func startRegularStream(video: Video, info: PlayerInfo, streamURL: URL) async {
        // For initial load always use the master HLS manifest so that AVPlayer
        // receives EXT-X-MEDIA alternate audio renditions (dubbed tracks, etc.).
        // Variant playlists omit EXT-X-MEDIA entries, which causes AudioTrackManager
        // to exit early and produce silent audio when a non-auto quality is preferred.
        // Quality is steered via AVPlayerItem hints (preferredMaximumResolution /
        // preferredPeakBitRate) which AVPlayer honours during ABR adaptation.
        let initialStreamURL = streamURL
        let initialMaxH: Int
        if settings.preferredQuality != .auto, let h = settings.preferredQuality.maxHeight {
            initialMaxH = h
            let matchingFormat = availableFormats.first { $0.height <= h }
            selectedFormat = matchingFormat
            playerLog.notice("Initial quality \(h)p — using master URL with ABR hints")
        } else {
            initialMaxH = 0  // unconstrained — resolved to .zero / 0 below
            playerLog.notice("Initial quality Auto — unconstrained (no resolution/bitrate cap)")
        }
        playerLog.notice("Starting AVPlayer with: \(initialStreamURL.logDescription)")
        session.lastAttemptedStreamURL = initialStreamURL
        // Browser UA plus Origin and Referer unlock the higher variants; direct files are signed for iOS.
        let isHLS = (info.hlsURL != nil && initialStreamURL == info.hlsURL)
        let initialUA = isHLS ? InnerTubeClients.Web.userAgent : InnerTubeClients.iOS.userAgent
        var initialHeaders: [String: String] = ["User-Agent": initialUA]
        if isHLS {
            initialHeaders["Origin"] = "https://www.youtube.com"
            initialHeaders["Referer"] = "https://www.youtube.com/"
        }
        let playerAsset = AVURLAsset(
            url: initialStreamURL,
            options: ["AVURLAssetHTTPHeaderFieldsKey": initialHeaders]
        )
        let item = AVPlayerItem(asset: playerAsset)
        // .spectral gives the highest-quality pitch-preserving time-stretch at
        // non-1× speeds, reducing the tinny/phase artefacts audible on AirPods
        // compared to the default .timeDomain algorithm.
        item.audioTimePitchAlgorithm = .spectral
        // Fast-start: require only 0.5 s of buffered content before the first frame
        // fires (readyToPlay). At 360p / 1.5 Mbps this is ~94 KB — well under a
        // single CDN segment. The forward buffer is reset to system default (0) in
        // the quality ramp task after readyToPlay so scrubbing has enough lookahead.
        item.preferredForwardBufferDuration = 0.5
        if info.hlsURL != nil {
            // Fast-start: cap initial ABR at 360p so AVPlayer picks a low-bitrate
            // variant for the first segment → first frame on screen as quickly as
            // possible. After .readyToPlay the hint is upgraded to the user's
            // preferred quality (see `observeRegularItem`).
            item.preferredMaximumResolution = Self.fastStartResolution
            item.preferredPeakBitRate = peakBitRate(for: 360)
            let target = initialMaxH > 0 ? "\(initialMaxH)p" : "Auto"
            playerLog.notice("[fast-start] initial ABR hint → 360p (preferred target: \(target))")
        }
        // Install the item before wiring the observer, or statusStream may fire with stale state.
        player.replaceCurrentItem(with: item)
        duration = info.video.duration ?? 0
        observeRegularItem(item)

        // Commands are removed in suspend()/stop().
        setupRemoteCommandCenter()
        // Re-activate the audio session. stop() calls setActive(false) to release
        // the session to other apps; without this call on the next load() the player
        // starts silently because AVFoundation cannot acquire the inactive session.
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            playerLog.notice("[loadAsync] AVAudioSession activated before playback")
        } catch {
            playerLog.error("[loadAsync] AVAudioSession setActive(true) failed: \(error.localizedDescription)")
        }
        // Audio-only swap, stall watch, rate and Phase 2: the same for every route.
        await didStartPlayback(item, video: video, info: info, route: PlaybackRoute(.regular(hls: isHLS)))
    }

    /// Ends the load once `item` is ready and then lifts its fast-start quality cap; reloads the
    /// video when the item fails or never becomes ready.
    func observeRegularItem(_ item: AVPlayerItem) {
        itemObserverTask?.cancel()
        itemObserverTask = Task { [weak self] in
            for await status in item.statusStream(timeout: PlaybackTuning.itemStatusTimeout) {
                // A replaced item's news is not the current video's.
                guard let self, !Task.isCancelled, item === self.player.currentItem else { return }
                switch status {
                case .readyToPlay:
                    let elapsedMs = Int(Date().timeIntervalSince(self.session.videoLoadStartedAt) * 1000)
                    self.session.timeToPlayMs = elapsedMs
                    playerLog.notice(
                        "✅ AVPlayerItem readyToPlay — video=\(self.currentVideo?.id ?? "nil") rate=\(self.player.rate) timeControlStatus=\(self.player.timeControlStatus.rawValue) isAudioOnlyMode=\(self.isAudioOnlyMode)"
                    )
                    playerLog.notice(
                        "[benchmark] readyToPlay in \(elapsedMs) ms since load() — videoId=\(self.currentVideo?.id ?? "nil") title=\(self.currentVideo?.title ?? "nil")"
                    )
                    if elapsedMs > 4_000 {
                        AppLogger.logSlowVideoLoad(
                            videoId: self.currentVideo?.id ?? "unknown",
                            elapsedMs: elapsedMs,
                            streamType: self.route?.description ?? "unknown",
                            hasError: item.error != nil,
                            errorDescription: item.error?.localizedDescription
                        )
                    }
                    // Duration, saved position, audio tracks; dismisses the spinner now
                    // that the first frame is ready, not after player.rate is set, which
                    // dismissed it before buffering completed on slow networks (#53).
                    self.itemBecameReady(item)
                    // Upgrade the ABR hints after the first frame; a hint update, no item replacement.
                    if self.awaitsQualityRamp(item) {
                        let targetMaxH = self.settings.preferredQuality.maxHeight
                        let session = self.session
                        Task { [weak self, weak readyItem = item] in
                            try? await Task.sleep(for: PlaybackTuning.fastStartRampDelay)
                            guard let self, !Task.isCancelled else { return }
                            session.timeToHighQualityMs = Int(
                                Date().timeIntervalSince(session.videoLoadStartedAt) * 1000)
                            // Reset to system default so scrubbing has a comfortable
                            // forward buffer after the first frame is on screen.
                            readyItem?.preferredForwardBufferDuration = 0
                            if let h = targetMaxH {
                                let hf = CGFloat(h)
                                readyItem?.preferredMaximumResolution = CGSize(width: hf * 4, height: hf)
                                readyItem?.preferredPeakBitRate = self.peakBitRate(for: h)
                                playerLog.notice("[fast-start] ABR ramp → \(h)p + buffer unconstrained")
                            } else {
                                readyItem?.preferredMaximumResolution = .zero
                                readyItem?.preferredPeakBitRate = 0
                                playerLog.notice(
                                    "[fast-start] ABR ramp → Auto (unconstrained) + buffer unconstrained")
                            }
                        }
                    }
                case .failed:
                    let err = item.error?.logDescription ?? "nil"
                    playerLog.error("❌ AVPlayerItem failed: \(err)")
                    self.reloadAfterPrimaryFailure(error: item.error)
                case .unknown:
                    playerLog.notice("AVPlayerItem status: unknown (loading)")
                @unknown default:
                    break
                }
            }
            // The stream ended without ready or failed: the deadline passed. A route that
            // replaced the item meanwhile has its own handling.
            guard let self, !Task.isCancelled, item.status == .unknown, item === self.player.currentItem
            else { return }
            playerLog.error("❌ AVPlayerItem not ready after \(PlaybackTuning.itemStatusTimeout) — reloading")
            self.reloadAfterPrimaryFailure(error: AVPlayerItem.statusTimeoutError)
        }
    }

    /// The regular path's item failed or never became ready: reload the video with fresh
    /// URLs where it stopped.
    func reloadAfterPrimaryFailure(error: Error?) {
        guard let video = currentVideo else {
            self.error = error
            return
        }
        session.exhaustiveRetryTask?.cancel()
        session.exhaustiveRetryTask = loadBoundTask { await self.reloadInPlace(video: video, originalError: error) }
    }
}
