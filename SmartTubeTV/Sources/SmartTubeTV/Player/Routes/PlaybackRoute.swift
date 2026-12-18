import SmartTubeCore

/// What plays the current video: set once by `didStartPlayback` when a route's item starts,
/// cleared by `load()`. Decisions about the playing stream (quality caps in place, the
/// connection watch, audio-only, Stats for Nerds) read it instead of asking which helper
/// objects happen to exist.
struct PlaybackRoute: Equatable, Sendable, CustomStringConvertible {
    enum Stream: Equatable, Sendable {
        /// The load's own answer as it is: YouTube's HLS stream, or else its progressive file.
        case regular(hls: Bool)
        /// One client's answer, as `StreamPlan` orders its streams: HLS, a composition or the progressive file.
        case attempt(StreamAttempt)
        /// AV1 files as an HLS playlist of byte ranges (`InMemoryPlaylistLoader`); `blocked` when
        /// the files came through the TV sign-in after a network block.
        case av1(blocked: Bool)
        /// VP9 WebM files rewrapped by the local `WebMRemuxServer`, after a network block.
        case webM(hdr: Bool)
    }

    var stream: Stream
    /// An audio-only item replaced the stream's item (audio-only mode).
    var audioOnly = false

    init(_ stream: Stream) { self.stream = stream }

    /// The route's label in the device log and Stats for Nerds.
    var description: String {
        switch stream {
        case .regular(let hls): hls ? "primaryHLS" : "primaryDirect"
        case .attempt(let attempt): attempt.description
        case .av1: StreamAttempt(.visionOS, .firstChoice, .av1).description
        case .webM(let hdr): hdr ? "TVSignIn/VP9 HDR" : "TVSignIn/VP9"
        }
    }

    /// The fallback client whose answer plays, if one does.
    var source: FallbackSource? {
        if case .attempt(let attempt) = stream { return attempt.source }
        return nil
    }

    /// The client whose answer's files the stream plays, where another client could replace
    /// it: the attempt's client, or VisionOS for its AV1 files.
    var answeringSource: FallbackSource? {
        switch stream {
        case .attempt(let attempt): attempt.source
        case .av1(blocked: false): .visionOS
        case .regular, .av1(blocked: true), .webM: nil
        }
    }

    /// The route shown to the user after a network block; nil when the stream came the normal way.
    var blockedNetworkRoute: BlockedNetworkRoute? {
        switch stream {
        case .av1(blocked: true): .av1
        case .webM(let hdr): .vp9(hdr: hdr)
        default: nil
        }
    }

    /// Whether the item holds every height, so a quality pick caps it in place instead of
    /// reloading (a reload only accepts MP4 or YouTube's HLS).
    var capsQualityInPlace: Bool {
        switch stream {
        case .av1, .webM: true
        case .regular, .attempt: false
        }
    }

    /// Whether the AV1 byte-range playlist plays.
    var isAV1: Bool {
        if case .av1 = stream { return true }
        return false
    }

    /// Whether the local WebM remux server serves the stream.
    var isLocallyServed: Bool {
        if case .webM = stream { return true }
        return false
    }
}
