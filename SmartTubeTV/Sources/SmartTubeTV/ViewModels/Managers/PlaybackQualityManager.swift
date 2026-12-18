import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Player Abstraction

/// Lets tests replace items without real playback.
@MainActor
protocol PlayerItemSwappable: AnyObject {
    func replaceCurrentItem(with item: AVPlayerItem?)
}

// MARK: - QualityContext

/// Read-only (and narrowly write-accessible) context that `PlaybackQualityManager` pulls
/// from its coordinator (`PlaybackViewModel`).
@MainActor
protocol QualityContext: AnyObject {
    var playerInfo: PlayerInfo? { get }
    var settings: AppSettings { get }
    var currentTime: TimeInterval { get }
}

// MARK: - QualityEventHandler

/// Callbacks fired by `PlaybackQualityManager` when a player-item state change requires
/// coordinator-level action (seek, audio-track load, error recovery).
@MainActor
protocol QualityEventHandler: AnyObject {
    /// Called right before a quality-switch `AVPlayerItem` replaces the current one.
    func qualityItemWillPlay(from url: URL)
    /// Called when a quality-switch `AVPlayerItem` becomes `.readyToPlay`.
    /// The coordinator must seek to `seekTo` (if > 0), restart playback if the video was playing,
    /// and load audio tracks.
    func qualityItemDidBecomeReady(_ item: AVPlayerItem, seekTo: TimeInterval)
    /// Called when a quality-switch `AVPlayerItem` enters `.failed` with the full error context.
    /// The coordinator uses `qualityRecoveryAction(for:quality:hasAppliedH264Cap:)` to
    /// dispatch the appropriate recovery path.
    func qualityItemDidFail(
        error: Error?,
        quality: AppSettings.VideoQuality,
        hasAppliedH264Cap: Bool  // snapshot: avoid race with qualityManager.hasAppliedH264Cap
    ) async
    /// Called when quality needs to change for a DASH/MP4-only video (no HLS URL available).
    /// The coordinator must rebuild the `AVMutableComposition` from `videoURL` + `audioURL`
    /// and seek to `seekTo` once `.readyToPlay` fires.
    func qualitySelectDASHFormat(videoURL: URL, audioURL: URL, seekTo: TimeInterval) async
    /// Written by `reloadHLSItem` around `player.replaceCurrentItem` to suppress
    /// rate-observer false positives during the item swap.
    var isSwappingItem: Bool { get set }
    /// Holds currentTime during the switch so a user seek isn't overwritten.
    var isQualityChangePending: Bool { get set }
}

/// Combined alias used by `PlaybackQualityManager.delegate`.
typealias QualityDelegate = QualityContext & QualityEventHandler

// MARK: - PlaybackQualityManager

/// Owns the quality state.
@MainActor
@Observable
final class PlaybackQualityManager {

    // MARK: - State

    var selectedFormat: VideoFormat?
    /// The quality label most recently chosen by the user (e.g. "720p60").
    /// Unlike `selectedFormat`, this is NOT cleared when a CDN/composition failure
    /// reverts `selectedFormat` to nil. It reflects user *intent*, used by the
    /// Stats for Nerds "Selected" row and by UI tests that verify selectFormat was called.
    /// Cleared only when the user picks Auto or a new video loads.
    var pendingQualityLabel: String = ""
    /// The user's quality pick for the *current video*, set by `selectFormat`.
    /// `nil` = no pick this video (the persisted default applies); `.auto` = the
    /// user explicitly chose Auto for this video. Unlike `selectedFormat`, this
    /// survives CDN-failure reverts; cleared only by `reset()` on a new video.
    var perVideoQuality: AppSettings.VideoQuality?
    var availableFormats: [VideoFormat] = []
    var hlsVariantURLs: [Int: URL] = [:]
    private var hlsPlaybackUserAgent = InnerTubeClients.Web.userAgent
    private var hlsPlaybackMaximumHeight: Int?
    private var hlsAllowedVideoCodecs: [String]?
    @ObservationIgnored private var nativeHLSProxyLoader: YTHLSProxyLoader?
    @ObservationIgnored private var audioRenditionProxyLoader: YTHLSProxyLoader?
    var hasAppliedH264Cap: Bool = false
    @ObservationIgnored var qualityTask: Task<Void, Never>?
    @ObservationIgnored private var itemObserverTask: Task<Void, Never>?
    /// How long a quality switch's new item may stay neither ready nor failed before the switch
    /// counts as failed. Shorter in tests only.
    @ObservationIgnored var itemReadyDeadline = PlaybackTuning.itemStatusTimeout

    // MARK: - Cross-load HLS manifest cache
    //
    // Delegated to HLSManifestCache.shared (SmartTubeCore). Survives reset() so
    // a failed variant fetch still fills the quality menu. See HLSManifestCache.

    static func cachedHLSVariants(for videoId: String, source: String) -> [Int: URL]? {
        HLSManifestCache.shared.variants(for: videoId, source: source)
    }

    static func cacheHLSVariants(_ variants: [Int: URL], for videoId: String, source: String) {
        HLSManifestCache.shared.store(variants, for: videoId, source: source)
    }

    // MARK: - Dependencies

    @ObservationIgnored weak var delegate: (any QualityDelegate)?
    let player: any PlayerItemSwappable
    @ObservationIgnored let environment: PlaybackEnvironment

    // MARK: - Init

    init(player: any PlayerItemSwappable, environment: PlaybackEnvironment = PlaybackEnvironment()) {
        self.player = player
        self.environment = environment
    }

    // MARK: - Interface

    func reset() {
        selectedFormat = nil
        pendingQualityLabel = ""
        perVideoQuality = nil
        availableFormats = []
        hlsVariantURLs = [:]
        hlsPlaybackUserAgent = InnerTubeClients.Web.userAgent
        hlsPlaybackMaximumHeight = nil
        hlsAllowedVideoCodecs = nil
        nativeHLSProxyLoader = nil
        audioRenditionProxyLoader = nil
        hasAppliedH264Cap = false
        qualityTask?.cancel()
        qualityTask = nil
        itemObserverTask?.cancel()
        itemObserverTask = nil
    }

    func cancel() {
        qualityTask?.cancel()
        qualityTask = nil
        hasAppliedH264Cap = false
        itemObserverTask?.cancel()
        itemObserverTask = nil
    }

    /// Switch to a specific quality. Pass `.auto` to return to Auto (no resolution cap).
    /// - Parameter inPlaceItem: an HLS item whose master already holds every quality (the
    ///   tvOS AV1 playlist, the WebM remux item). Its resolution is capped instead of being reloaded, since a
    ///   reload would replace it with YouTube's own HLS stream.
    func selectFormat(_ format: VideoFormat?, inPlace inPlaceItem: AVPlayerItem? = nil) {
        let previousLabel = selectedFormat.map { "\($0.height)p" } ?? "Auto"
        let newLabel = format.map { "\($0.height)p" } ?? "Auto"
        playerLog.notice("[quality] selectFormat: \(previousLabel) → \(newLabel)")
        selectedFormat = format
        pendingQualityLabel = format?.qualityLabel ?? ""
        let quality: AppSettings.VideoQuality
        if let fmt = format {
            // 4320p and 2880p entries have no tier of their own: they count as the highest one.
            let tierHeight = min(fmt.nominalHeight, AppSettings.VideoQuality.q2160.maxHeight ?? fmt.nominalHeight)
            if let matched = AppSettings.VideoQuality.from(height: tierHeight) {
                quality = matched
            } else {
                playerLog.error(
                    "selectFormat: non-standard height \(fmt.height)p — no matching VideoQuality; falling back to .auto"
                )
                assertionFailure(
                    "selectFormat received format with non-standard height \(fmt.height) not in VideoQuality enum")
                quality = .auto
            }
        } else {
            quality = .auto
        }
        perVideoQuality = quality
        qualityTask?.cancel()
        qualityTask = nil
        if let inPlaceItem {
            applyInPlaceCap(to: inPlaceItem, cap: quality.maxHeight)
            return
        }
        guard let delegate else {
            playerLog.error("[quality] selectFormat: delegate is nil — quality reload skipped")
            return
        }
        let savedTime = delegate.currentTime
        qualityTask = Task { [weak self] in
            guard let self else { return }
            if self.delegate?.playerInfo?.hlsURL != nil {
                await self.reloadHLSItem(seekTo: savedTime, quality: quality)
            } else {
                await self.reloadDASHItem(seekTo: savedTime, format: format)
            }
        }
    }

    func reloadHLSItem(seekTo time: TimeInterval, quality: AppSettings.VideoQuality) async {
        guard let hlsURL = delegate?.playerInfo?.hlsURL else {
            playerLog.error(
                "[quality] reloadHLSItem: playerInfo.hlsURL is nil — video is DASH/MP4 only, HLS quality switch not possible"
            )
            return
        }
        guard !Task.isCancelled else { return }
        // Web-client manifests expect a browser context (Origin + Referer).
        let uaOpts: [String: Any] = [
            "AVURLAssetHTTPHeaderFieldsKey": [
                "User-Agent": hlsPlaybackUserAgent,
                "Origin": "https://www.youtube.com",
                "Referer": "https://www.youtube.com/",
            ]
        ]
        // Always use the master HLS URL so EXT-X-MEDIA alternate audio renditions are
        // preserved after a quality switch. YouTube variant playlists at 480p+ are
        // video-only and have no EXT-X-MEDIA groups → silent audio when used directly.
        // Quality preference is applied as ABR hints (preferredMaximumResolution +
        // preferredPeakBitRate), which strongly guide AVPlayer without replacing the item.
        itemObserverTask?.cancel()
        let asset = makeHLSAsset(url: hlsURL, options: uaOpts)
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .spectral
        // Reduce startup latency after a quality switch: play as soon as 2 s is buffered.
        item.preferredForwardBufferDuration = 2.0
        Task { [weak item, clock = environment.clock] in
            await clock.sleep(PlaybackTuning.startupBufferResetDelay)
            item?.preferredForwardBufferDuration = 0
        }
        let requestedCap = quality.maxHeight
        let effectiveCap =
            hlsPlaybackMaximumHeight.map { min(requestedCap ?? $0, $0) }
            ?? requestedCap
        applyABRHints(to: item, cap: effectiveCap)
        itemObserverTask = Task { [weak self, environment = self.environment, deadline = itemReadyDeadline] in
            for await status in environment.statusStream(of: item, timeout: deadline) {
                guard let self, !Task.isCancelled else { return }
                switch status {
                case .readyToPlay:
                    let size = item.presentationSize
                    playerLog.notice(
                        "✅ Quality-switch readyToPlay — presentationSize=\(Int(size.width))x\(Int(size.height))")
                    self.delegate?.qualityItemDidBecomeReady(item, seekTo: time)
                case .failed:
                    let err = item.error?.logDescription ?? "nil"
                    playerLog.error("❌ Quality-switch AVPlayerItem failed: \(err)")
                    await self.delegate?.qualityItemDidFail(
                        error: item.error,
                        quality: quality,
                        hasAppliedH264Cap: self.hasAppliedH264Cap
                    )
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
            await self?.failSwitchIfNotReady(item, quality: quality)
        }
        delegate?.isQualityChangePending = true
        delegate?.qualityItemWillPlay(from: hlsURL)
        delegate?.isSwappingItem = true
        player.replaceCurrentItem(with: item)
        delegate?.isSwappingItem = false
    }

    func configureHLSPlayback(
        userAgent: String,
        maximumHeight: Int?,
        allowedVideoCodecs: [String]?
    ) {
        hlsPlaybackUserAgent = userAgent
        hlsPlaybackMaximumHeight = maximumHeight
        hlsAllowedVideoCodecs = allowedVideoCodecs
        nativeHLSProxyLoader = nil
    }

    /// Master manifest the HLS proxy last served to AVFoundation, if the proxy is in use.
    var currentHLSMultivariantManifest: String? { nativeHLSProxyLoader?.lastMultivariantManifest }

    /// An asset for an audio rendition playlist of the current HLS stream, requested as the
    /// stream's own playlists are. It gets its own proxy: the resource loader holds its delegate
    /// weakly, and the video item's proxy must outlive a rendition that fails to open.
    func makeHLSAudioRenditionAsset(url: URL) -> AVURLAsset? {
        guard let proxyURL = url.proxyURL else { return nil }
        let loader = YTHLSProxyLoader(ua: hlsPlaybackUserAgent)
        let asset = AVURLAsset(
            url: proxyURL,
            options: [
                "AVURLAssetHTTPHeaderFieldsKey": [
                    "User-Agent": hlsPlaybackUserAgent,
                    "Origin": "https://www.youtube.com",
                    "Referer": "https://www.youtube.com/",
                ]
            ])
        asset.resourceLoader.setDelegate(loader, queue: .global(qos: .userInitiated))
        audioRenditionProxyLoader = loader
        return asset
    }

    func makeHLSAsset(url: URL, options: [String: Any]) -> AVURLAsset {
        guard let allowedVideoCodecs = hlsAllowedVideoCodecs,
            let proxyURL = url.proxyURL
        else {
            nativeHLSProxyLoader = nil
            return AVURLAsset(url: url, options: options)
        }
        let loader = YTHLSProxyLoader(
            ua: hlsPlaybackUserAgent,
            maximumVideoHeight: hlsPlaybackMaximumHeight,
            allowedVideoCodecs: allowedVideoCodecs
        )
        let asset = AVURLAsset(url: proxyURL, options: options)
        asset.resourceLoader.setDelegate(loader, queue: .global(qos: .userInitiated))
        nativeHLSProxyLoader = loader
        return asset
    }

    /// Switches quality for a DASH/MP4-only video (no HLS URL) by rebuilding the composition
    /// from the selected format's video URL and the best available adaptive audio URL.
    private func reloadDASHItem(seekTo time: TimeInterval, format: VideoFormat?) async {
        guard let info = delegate?.playerInfo else {
            playerLog.error("[quality] reloadDASHItem: playerInfo is nil — quality reload skipped")
            return
        }
        guard !Task.isCancelled else { return }

        let label = format.map { "\($0.height)p" } ?? "Auto"

        // availableFormats may hold another client's URLs (SABR, -11828); playerInfo.formats comes from the client
        // that plays.
        let videoURL: URL?
        if let fmt = format {
            let infoMp4Heights = info.formats
                .filter { $0.mimeType.hasPrefix("video/mp4") && !$0.mimeType.contains(", ") && $0.url != nil }
                .map { "\($0.height)p" }
                .joined(separator: ",")
            playerLog.notice(
                "[quality] reloadDASHItem: requested=\(fmt.height)p playerInfo mp4 heights=[\(infoMp4Heights)]")

            let h264Pref = delegate?.settings.prefersH264Formats ?? false
            let bestFromInfo = PlaybackQualityManager.selectBestVideoFormat(
                from: info.formats, preferredMaxHeight: fmt.height,
                preferH264: h264Pref
            )
            let resolvedHeight = bestFromInfo?.height ?? -1
            playerLog.notice(
                "[quality] reloadDASHItem: preferH264=\(h264Pref) selectBestVideoFormat(maxH=\(fmt.height)) → resolvedHeight=\(resolvedHeight)p codec=\(bestFromInfo?.mimeType ?? "nil")"
            )

            // Guard: selectBestVideoFormat falls back to the highest available format when
            // no format at or below preferredMaxHeight exists. Only use the result if it
            // actually satisfies the height constraint — otherwise fall through to the
            // availableFormats URL path to avoid silently rebuilding at the wrong quality.
            if let matchedFmt = bestFromInfo, matchedFmt.height <= fmt.height, let infoURL = matchedFmt.url {
                videoURL = infoURL
                playerLog.notice("[quality] reloadDASHItem: ✅ resolved \(matchedFmt.height)p from playerInfo.formats")
            } else if fmt.mimeType.hasPrefix("video/mp4") {
                // playerInfo lacks this quality at or below — fall back to availableFormats URL.
                playerLog.notice(
                    "[quality] reloadDASHItem: ⚠️ \(fmt.height)p not in playerInfo ≤\(fmt.height)p (best=\(resolvedHeight)p), using availableFormats URL"
                )
                videoURL = fmt.url
            } else {
                playerLog.error("[quality] reloadDASHItem: non-MP4 format (\(fmt.mimeType)) not in playerInfo.formats")
                videoURL = nil
            }
        } else {
            videoURL =
                PlaybackQualityManager.selectBestVideoFormat(
                    from: info.formats, preferredMaxHeight: nil,
                    preferH264: delegate?.settings.prefersH264Formats ?? false
                )?.url
        }

        guard let videoURL else {
            // Muxed 360p fallback: retry exhaustively for adaptive streams.
            playerLog.error(
                "[quality] reloadDASHItem: no video URL for quality=\(label) — triggering 403 recovery retry")
            selectedFormat = nil
            let retryErr = NSError(
                domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile,
                userInfo: [NSLocalizedDescriptionKey: "No adaptive video URL — re-fetching player info"])
            await delegate?.qualityItemDidFail(error: retryErr, quality: .auto, hasAppliedH264Cap: hasAppliedH264Cap)
            return
        }
        guard let audioURL = info.bestAdaptiveAudioURL else {
            // Muxed 360p fallback: retry exhaustively for adaptive streams.
            playerLog.error("[quality] reloadDASHItem: no adaptive audio URL — triggering 403 recovery retry")
            selectedFormat = nil
            let retryErr = NSError(
                domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile,
                userInfo: [NSLocalizedDescriptionKey: "No adaptive audio URL — re-fetching player info"])
            await delegate?.qualityItemDidFail(error: retryErr, quality: .auto, hasAppliedH264Cap: hasAppliedH264Cap)
            return
        }

        // rqh=1 URLs hang loadTracks: skip the rebuild and revert to Auto.
        if Self.urlHasRqhEnforcement(videoURL) || Self.urlHasRqhEnforcement(audioURL) {
            playerLog.notice("[quality] rqh=1 detected in DASH URL — skipping doomed rebuild, reverting to Auto")
            selectedFormat = nil
            pendingQualityLabel = ""
            return
        }

        let codecLabel = format?.codecShortLabel ?? ""
        playerLog.notice(
            "[quality] DASH switch → \(label)\(codecLabel.isEmpty ? "" : " (\(codecLabel))") videoURL=\(videoURL.lastPathComponent.prefix(60))"
        )
        await delegate?.qualitySelectDASHFormat(videoURL: videoURL, audioURL: audioURL, seekTo: time)
    }

    /// Sets `selectedFormat` to the best available format for the current quality preference,
    /// without returning a URL. Call this when the master HLS URL is already being used and
    /// only the `selectedFormat` state needs to reflect the preference (e.g. fallback paths
    /// that keep the master URL for EXT-X-MEDIA audio rendition reasons).
    func setSelectedFormatForCurrentPreference() {
        guard let maxH = effectiveQuality.maxHeight else {
            selectedFormat = nil
            return
        }
        selectedFormat = availableFormats.first { $0.height <= maxH }
    }

    /// The quality cap recovery and stream-selection paths must honour:
    /// the per-video pick when one exists, otherwise the persisted default.
    var effectiveQuality: AppSettings.VideoQuality {
        perVideoQuality ?? delegate?.settings.preferredQuality ?? .auto
    }

    /// Fetches the HLS master manifest and returns a map of stream height → variant playlist URL.
    func fetchHLSVariantURLs(
        url: URL,
        userAgent: String = InnerTubeClients.Web.userAgent
    ) async -> [Int: URL] {
        var request = URLRequest(url: url)
        // Browser UA by default: the manifest CDN may serve only 360p to iOS-app UAs.
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        // Browser context headers (youtube.com origin), as the HLS proxy sends them.
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
        request.timeoutInterval = 8
        guard let (data, _) = try? await environment.http.data(for: request, over: .shared),
            let text = String(data: data, encoding: .utf8)
        else {
            playerLog.notice("HLS manifest fetch failed — showing all quality options")
            return [:]
        }
        let variants = parseHLSMasterManifest(text, baseURL: url.deletingLastPathComponent())
        playerLog.notice("HLS manifest parsed: heights=\(variants.keys.sorted().reversed())")
        return variants
    }

    /// Caps an HLS item's ABR at `cap` lines, or removes every constraint for Auto (`nil`).
    private func applyABRHints(to item: AVPlayerItem, cap: Int?) {
        if let cap {
            let h = CGFloat(cap)
            let peakBR = peakBitRate(for: cap)
            item.preferredMaximumResolution = CGSize(width: h * 4, height: h)
            item.preferredPeakBitRate = peakBR
            playerLog.notice(
                "Quality → \(cap)p via HLS master + ABR hints (maxRes=\(Int(h * 4))x\(cap) peakBR=\(Int(peakBR / 1_000_000))Mbps)"
            )
        } else {
            item.preferredMaximumResolution = .zero
            item.preferredPeakBitRate = 0
            playerLog.notice("Quality → Auto via HLS master (ABR unconstrained: .zero / 0)")
        }
    }

    func reloadHLSItemH264Capped(seekTo time: TimeInterval) async {
        guard let hlsURL = delegate?.playerInfo?.hlsURL else { return }
        guard !Task.isCancelled else { return }
        let uaOpts: [String: Any] = [
            "AVURLAssetHTTPHeaderFieldsKey": [
                "User-Agent": hlsPlaybackUserAgent,
                "Origin": "https://www.youtube.com",
                "Referer": "https://www.youtube.com/",
            ]
        ]
        let asset = makeHLSAsset(url: hlsURL, options: uaOpts)
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .spectral
        item.preferredMaximumResolution = CGSize(width: 1920, height: 1080)
        item.preferredPeakBitRate = peakBitRate(for: 1080)
        itemObserverTask?.cancel()
        itemObserverTask = Task { [weak self, environment = self.environment, deadline = itemReadyDeadline] in
            for await status in environment.statusStream(of: item, timeout: deadline) {
                guard let self, !Task.isCancelled else { return }
                switch status {
                case .readyToPlay:
                    self.delegate?.qualityItemDidBecomeReady(item, seekTo: time)
                    playerLog.notice("✅ H.264-capped AVPlayerItem readyToPlay")
                case .failed:
                    let err = item.error?.logDescription ?? "nil"
                    playerLog.error("❌ H.264-capped AVPlayerItem also failed: \(err)")
                    await self.delegate?.qualityItemDidFail(
                        error: item.error,
                        quality: .auto,
                        hasAppliedH264Cap: self.hasAppliedH264Cap
                    )
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
            await self?.failSwitchIfNotReady(item, quality: .auto)
        }
        delegate?.qualityItemWillPlay(from: hlsURL)
        delegate?.isSwappingItem = true
        player.replaceCurrentItem(with: item)
        delegate?.isSwappingItem = false
    }

    /// A switch whose item stayed neither ready nor failed past `itemReadyDeadline` fails like a
    /// refused one: fresh stream URLs and a reload where it stopped (`.retry403Recovery`).
    private func failSwitchIfNotReady(_ item: AVPlayerItem, quality: AppSettings.VideoQuality) async {
        guard !Task.isCancelled, environment.itemStatuses.status(of: item) == .unknown else { return }
        playerLog.error("❌ Quality-switch item not ready after \(itemReadyDeadline) — re-fetching player info")
        let timedOut = NSError(
            domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile,
            userInfo: [NSLocalizedDescriptionKey: "Quality switch timed out — re-fetching player info"])
        await delegate?.qualityItemDidFail(error: timedOut, quality: quality, hasAppliedH264Cap: hasAppliedH264Cap)
    }
}
