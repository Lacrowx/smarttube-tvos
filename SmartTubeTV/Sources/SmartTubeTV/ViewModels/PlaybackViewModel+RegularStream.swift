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

    /// Whether `item` still has the fast start's cap: it was never seen ready.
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
        logStep("[primary] trying \(initialStreamURL.logDescription)")
        session.lastAttemptedStreamURL = initialStreamURL
        // Browser UA plus Origin and Referer unlock the higher variants; direct files are signed for iOS.
        let isHLS = (info.hlsURL != nil && initialStreamURL == info.hlsURL)
        let initialUA = isHLS ? InnerTubeClients.Web.userAgent : InnerTubeClients.iOS.userAgent
        let headers = StreamHeaders(userAgent: initialUA, fromYouTubePage: isHLS)
        let playerAsset = AVURLAsset(url: initialStreamURL, options: headers.assetOptions)
        let item = AVPlayerItem(asset: playerAsset)
        // Fast-start: require only 0.5 s of buffered content before the first frame
        // fires (readyToPlay). At 360p / 1.5 Mbps this is ~94 KB — well under a
        // single CDN segment. The forward buffer is reset to system default (0) in
        // the quality ramp task after readyToPlay so scrubbing has enough lookahead.
        item.preferredForwardBufferDuration = 0.5
        if info.hlsURL != nil {
            // Fast-start: cap initial ABR at 360p so AVPlayer picks a low-bitrate
            // variant for the first segment → first frame on screen as quickly as
            // possible. After .readyToPlay the hint is upgraded to the user's
            // preferred quality (see `rampQuality`).
            item.preferredMaximumResolution = Self.fastStartResolution
            item.preferredPeakBitRate = peakBitRate(for: 360)
            let target = initialMaxH > 0 ? "\(initialMaxH)p" : "Auto"
            playerLog.notice("[fast-start] initial ABR hint → 360p (preferred target: \(target))")
        }
        duration = info.video.duration ?? 0
        let label = PlaybackRoute(.regular(hls: isHLS)).description
        install(item, for: video) { [weak self] in self?.regularItem(item, of: video, label: label, became: $0) }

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

    /// Ends the load once the regular stream's `item` is ready and then lifts its fast-start quality
    /// cap; reloads the video when the item doesn't play.
    func regularItem(_ item: AVPlayerItem, of video: Video, label: String, became outcome: InstallOutcome) {
        switch outcome {
        case .ready:
            loadedItemBecameReady(item, video: video, label: label)
            if awaitsQualityRamp(item) { rampQuality(of: item) }
        case .failed, .timedOut:
            logFailure(outcome, label: label)
            reloadAfterPrimaryFailure(error: outcome.error)
        case .superseded:
            break
        }
    }

    /// Lifts the fast start's cap to the preferred quality shortly after the first frame: new hints
    /// for the same item.
    private func rampQuality(of item: AVPlayerItem) {
        let height = settings.preferredQuality.maxHeight
        let session = self.session
        Task { [weak self, weak item, clock = environment.clock] in
            await clock.sleep(PlaybackTuning.fastStartRampDelay)
            guard let self, !Task.isCancelled else { return }
            session.timeToHighQualityMs = Int(Date().timeIntervalSince(session.videoLoadStartedAt) * 1000)
            // The system's own buffer again, so scrubbing has enough lookahead.
            item?.preferredForwardBufferDuration = 0
            item?.preferredMaximumResolution = height.map { CGSize(width: $0 * 4, height: $0) } ?? .zero
            item?.preferredPeakBitRate = height.map { self.peakBitRate(for: $0) } ?? 0
            playerLog.notice(
                "[fast-start] ABR ramp → \(height.map { "\($0)p" } ?? "Auto (unconstrained)") + buffer unconstrained")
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
