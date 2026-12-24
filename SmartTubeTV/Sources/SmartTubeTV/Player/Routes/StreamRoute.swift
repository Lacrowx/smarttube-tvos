import AVFoundation
import SmartTubeCore

/// One way to play a video from a client's answer. `StreamPlan` decides which ones are tried and in
/// what order; `PlaybackViewModel.play(_:for:)` plays what a route prepares.
@MainActor
protocol StreamRoute {
    /// What plays once the route's item starts; its description labels the route's log lines.
    var route: PlaybackRoute { get }

    /// Builds the route's item. It may read `load` and log to it, but changes nothing there: what a
    /// replaced load prepared is dropped. Throws `StreamUnavailable` when this route can't play the video.
    func prepare(for load: PlaybackSession, in context: RouteContext) async throws -> PreparedStream
}

/// What became of the attempt to play a stream.
enum StreamResult {
    case plays
    case fails
    /// Nothing came: neither the stream nor a refusal. Another client's stream from the same servers would most
    /// likely stay away as well.
    case staysSilent
}

/// Why a route has nothing to play: expected now and then, unlike other errors.
struct StreamUnavailable: Error, CustomStringConvertible {
    let description: String
    init(_ reason: String) { description = reason }
}

/// What the routes read besides the load.
struct RouteContext {
    let api: any InnerTubeAPIProtocol
    let settings: AppSettings
    let environment: PlaybackEnvironment
    let preloadCache: any PlaybackPreloadCache

    /// Whether VP9 is chosen over H.264 where there is both.
    @MainActor var allowsVP9: Bool { settings.tvVideoCodec != .h264 && environment.decoders.vp9() }

    /// How `source`'s HLS stream is played.
    @MainActor
    func hlsPolicy(of source: FallbackSource) -> HLSPlaybackPolicy {
        .resolve(source: source, isHLS: true, allowsVP9: allowsVP9, allowsHDR: environment.allowsHDR())
    }

    /// What loads the segments of the playlist at `stream`, or that file and the others of its answer,
    /// with `headers`; nil when AVPlayer can.
    @MainActor
    func streamServer(for stream: URL, headers: StreamHeaders) async -> IPv4StreamServer? {
        guard await api.playsOnlyOverIPv4(stream) else { return nil }
        let server = IPv4StreamServer(headers: headers, http: environment.http)
        return await server.start() ? server : nil
    }
}

/// An item ready for the player and what belongs to it. The load keeps it while its item is the
/// video's (`PlaybackSession.stream`).
@MainActor
final class PreparedStream {
    let item: AVPlayerItem
    let route: PlaybackRoute
    /// The answer it comes from.
    let info: PlayerInfo
    /// What an error log names as the stream.
    let url: URL?
    /// What the quality menu offers with it.
    let formats: [VideoFormat]
    /// The answer's audio file it plays, where it plays one beside the video's files.
    let audio: VideoFormat?
    /// How an HLS stream of YouTube's is played; nil for the others.
    let hls: HLS?

    /// What serves the item; stopped when the load lets go of the stream.
    let helper: (any StreamHelper)?
    var ipv4Server: IPv4StreamServer? { helper as? IPv4StreamServer }
    var loadsOverIPv4: Bool {
        ipv4Server != nil || (helper as? any HLSServer)?.loadsOverIPv4 == true
    }
    /// The item itself starts at the load's resume position, so nothing seeks there afterwards.
    let startsAtResumePosition: Bool

    struct HLS {
        let policy: HLSPlaybackPolicy
        /// Its variant playlists by height, where known.
        let variants: [Int: URL]
        /// Serves the filtered playlists (the asset holds it weakly).
        let proxy: YTHLSProxyLoader?

        /// The master playlist as the proxy last served it to AVFoundation.
        var servedPlaylist: String? { proxy?.lastMultivariantManifest }
    }

    init(
        item: AVPlayerItem, route: PlaybackRoute, info: PlayerInfo, url: URL?, formats: [VideoFormat],
        audio: VideoFormat? = nil, hls: HLS? = nil, helper: (any StreamHelper)? = nil,
        startsAtResumePosition: Bool = false
    ) {
        self.item = item
        self.route = route
        self.info = info
        self.url = url
        self.formats = formats
        self.audio = audio
        self.hls = hls
        self.helper = helper
        self.startsAtResumePosition = startsAtResumePosition
    }
}

/// Something an item plays through besides its asset, which holds it weakly or not at all.
protocol StreamHelper: AnyObject {
    /// Yields when AVPlayer waits for the stream's beginning in vain; nil when the helper can't tell.
    var silence: AsyncStream<Void>? { get }
    /// What came from YouTube so far, where AVPlayer can't tell how fast; nil when its access log can.
    var transferred: Transferred? { get }
    func stop()
}

/// Makes an HLS stream of files the app loads itself.
protocol HLSServer: StreamHelper {
    var loadsOverIPv4: Bool { get }
    var multivariantPlaylist: String { get }
}

/// Bytes, and the seconds they took.
struct Transferred: Equatable, Sendable {
    var bytes: Int64 = 0
    var seconds = 0.0
}

extension StreamHelper {
    var silence: AsyncStream<Void>? { nil }
    var transferred: Transferred? { nil }
}
