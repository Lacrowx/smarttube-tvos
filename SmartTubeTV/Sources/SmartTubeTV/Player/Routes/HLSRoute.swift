import AVFoundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

/// A client's HLS stream.
struct HLSRoute: StreamRoute {
    let attempt: StreamAttempt
    let info: PlayerInfo
    let playlist: URL

    var route: PlaybackRoute { PlaybackRoute(.attempt(attempt)) }

    func prepare(for load: PlaybackSession, in context: RouteContext) async throws -> PreparedStream {
        load.logStep("[\(attempt)] trying \(playlist.logDescription)")
        var policy = context.hlsPolicy(of: attempt.source)
        let (userAgent, api, http) = (policy.userAgent, context.api, context.environment.http)
        let rateFile = policy.filtersMasterManifest ? frameRateFile : nil
        async let exactFrameRate = Self.exactFrameRate(of: rateFile, userAgent: userAgent, api: api, http: http)
        let (allVariants, fromCache) = await variants(for: load, policy: policy, in: context.environment)
        policy.exactFrameRate = await exactFrameRate
        let variants = policy.maximumHeight.map { cap in allVariants.filter { $0.key <= cap } } ?? allVariants
        let height = policy.cappedHeight(
            requested: context.environment.maximumHeight(
                for: load.quality.effectiveQuality(preferred: context.settings.preferredQuality)))
        let url = streamURL(variants: variants, areCached: fromCache, policy: policy, height: height)

        let segmentServer = await context.streamServer(for: playlist, headers: policy.headers)
        // AVFoundation's native HLS sends our user agent on playlist and segment requests.
        let (asset, proxy) = policy.makeAsset(url: url, segmentServer: segmentServer)
        let item = AVPlayerItem(asset: asset)
        item.capQuality(at: height)
        playerLog.notice(
            "[\(attempt)] HLS: \(variants.count) variants, plays \(url.lastPathComponent) up to \(height.map { "\($0)p" } ?? "any height"), exact frame rate \(policy.exactFrameRate.map { "\($0)" } ?? "unknown")"
        )
        return PreparedStream(
            item: item, route: route, info: info, url: url,
            formats: menu(for: load, variants: variants, policy: policy),
            hls: PreparedStream.HLS(policy: policy, variants: variants, proxy: proxy),
            helper: segmentServer)
    }

    /// What to read the video's exact frame rate from, as the playlist only has the rounded one: the
    /// smallest file with the full rate (some videos have half of it in the lowest qualities). None for
    /// a live stream, whose files have no index.
    private var frameRateFile: URL? {
        guard !info.video.isLive else { return nil }
        let files = info.formats.filter {
            $0.mimeType.hasPrefix("video/mp4") && !$0.mimeType.contains(", ") && $0.url != nil
        }
        let fullRate = files.map(\.fps).max()
        return files.filter { $0.fps == fullRate }.min { $0.height < $1.height }?.url
    }

    private static func exactFrameRate(
        of file: URL?, userAgent: String, api: any InnerTubeAPIProtocol, http: any MediaHTTP
    ) async -> Double? {
        guard let file else { return nil }
        return await StreamFile(
            url: file, userAgent: userAgent, http: http, overIPv4: api.playsOnlyOverIPv4(file),
            deadline: PlaybackTuning.frameRateDeadline, retries: false
        ).mp4Index(within: 65_536)?.frameRate
    }

    /// The variant playlists by height, fetched fresh. When the fetch returns nothing, the ones cached
    /// for the same video and client fill in, but only for the quality menu: they may have expired.
    private func variants(
        for load: PlaybackSession, policy: HLSPlaybackPolicy, in environment: PlaybackEnvironment
    ) async -> (urls: [Int: URL], fromCache: Bool) {
        let source = attempt.manifestCacheSource
        let fetched =
            policy.filtersMasterManifest
            ? await environment.hlsVariants(of: playlist, userAgent: policy.userAgent)
            : await environment.hlsVariants(of: playlist)
        // A cancelled fetch's answer (or its empty one) says nothing about the stream.
        guard !Task.isCancelled else { return ([:], false) }
        if !fetched.isEmpty {
            HLSManifestCache.shared.store(fetched, for: load.video.id, source: source)
            return (fetched, false)
        }
        guard let cached = HLSManifestCache.shared.variants(for: load.video.id, source: source) else {
            return ([:], false)
        }
        playerLog.notice("[\(attempt)] HLS: fetch empty, cached variants for the menu only (\(cached.count))")
        return (cached, true)
    }

    /// The variant to play: variant playlists play where the master stalls on manifest.googlevideo.com
    /// (it needs session auth AVPlayer lacks). A filtered master or cached variants play the master.
    private func streamURL(
        variants: [Int: URL], areCached: Bool, policy: HLSPlaybackPolicy, height: Int?
    ) -> URL {
        guard !policy.filtersMasterManifest, !areCached else { return playlist }
        let highest = variants.max { $0.key < $1.key }
        // The pick for this video counts before the default: a recovery after a refused file must not
        // silently revert it (`effectiveQuality`).
        let wanted = height.flatMap { height in variants.filter { $0.key <= height }.max { $0.key < $1.key } }
        return (wanted ?? highest)?.value ?? playlist
    }

    /// The heights this stream has.
    private func menu(
        for load: PlaybackSession, variants: [Int: URL], policy: HLSPlaybackPolicy
    ) -> [VideoFormat] {
        let formats = policy.menuFormats(from: info.formats)
        // An earlier list's AV1 entries would be dropped below and hide the VP9 1440p and 2160p ones.
        var menu = policy.keepsVP9 ? formats : load.quality.richerMenu(formats)
        if policy.allowedVideoCodecs != nil {
            menu = menu.filter { policy.allowsFormat(height: $0.height, mimeType: $0.mimeType) }
        }
        return variants.isEmpty ? menu : menu.filter { variants.keys.contains($0.height) }
    }
}

/// The iOS HLS stream that came into the preload cache while a composition was tried: HLS brings the
/// other audio languages.
struct LateHLSRoute: StreamRoute {
    let attempt: StreamAttempt
    /// The answer whose composition didn't play.
    let info: PlayerInfo

    var route: PlaybackRoute { PlaybackRoute(.attempt(attempt.lateHLS)) }

    func prepare(for load: PlaybackSession, in context: RouteContext) async throws -> PreparedStream {
        let cached = await context.preloadCache.consume(videoId: load.video.id).playerInfo
        guard let cached, cached.sabr == nil, let playlist = cached.hlsURL, playlist != info.hlsURL else {
            throw StreamUnavailable("no HLS stream came meanwhile")
        }
        return try await HLSRoute(attempt: attempt.lateHLS, info: cached, playlist: playlist)
            .prepare(for: load, in: context)
    }
}
