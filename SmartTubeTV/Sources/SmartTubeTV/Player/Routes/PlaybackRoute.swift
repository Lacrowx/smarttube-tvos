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
        /// AV1 files as an HLS playlist of byte ranges (`InMemoryPlaylistLoader`): VisionOS's, or
        /// the TV sign-in's for the reason `tvSignIn` gives.
        case av1(tvSignIn: TVSignInUse?)
        /// The TV sign-in's VP9 WebM files, rewrapped by the local `TrackServer`.
        case webM(hdr: Bool, tvSignIn: TVSignInUse)
        /// A client's files over `SABRStream`, served by the local `TrackServer`, with their own sound or
        /// another client's surround sound.
        case sabr(SABRSource, surroundSound: SurroundSoundSource? = nil)
    }

    /// Why the TV sign-in's files play rather than another client's.
    enum TVSignInUse: Equatable, Sendable {
        /// The network is blocked, and only the TV sign-in gets formats.
        case networkBlock
        /// Only the TV sign-in's answer has the video's surround sound.
        case surroundSound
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
        case .av1(tvSignIn: .surroundSound): "TVSignIn/AV1 surround"
        case .av1: StreamAttempt(.visionOS, .firstChoice, .av1).description
        case .webM(let hdr, tvSignIn: .surroundSound): hdr ? "TVSignIn/VP9 HDR surround" : "TVSignIn/VP9 surround"
        case .webM(let hdr, _): hdr ? "TVSignIn/VP9 HDR" : "TVSignIn/VP9"
        case .sabr(let source, let sound):
            "\(source.rawValue)/SABR" + (sound.map { " \($0.rawValue) surround" } ?? "")
        }
    }

    /// The fallback client whose answer plays, if one does.
    var source: FallbackSource? {
        if case .attempt(let attempt) = stream { return attempt.source }
        return nil
    }

    /// The client whose answer's files the stream plays, where another client could replace
    /// it: the attempt's client, or VisionOS for its AV1 files. SABR has its own order of clients.
    var answeringSource: FallbackSource? {
        switch stream {
        case .attempt(let attempt): attempt.source
        case .av1(tvSignIn: nil): .visionOS
        case .regular, .av1, .webM, .sabr: nil
        }
    }

    /// Whether the stream is the TV sign-in's, played for the video's surround sound.
    var playsSurroundSound: Bool {
        switch stream {
        case .av1(tvSignIn: .surroundSound), .webM(_, tvSignIn: .surroundSound): true
        case .regular, .attempt, .av1, .webM, .sabr: false
        }
    }

    /// Whether surround sound plays, where the stream has it.
    var hasSurroundSound: Bool {
        switch stream {
        case .av1(tvSignIn: .some), .webM: true
        case .sabr(_, let surroundSound): surroundSound != nil
        case .av1(tvSignIn: nil), .regular, .attempt: false
        }
    }

    /// Whether the stream has at most 1080p, also of a video with more.
    var stopsAtHD: Bool {
        switch stream {
        case .av1, .webM: false
        case .attempt(let attempt):
            attempt.method != .hls || ![.visionOS, .iOSGoogleApp, .iOSProducer].contains(attempt.source)
        case .sabr(let source, _): source == .iOSProducer
        case .regular: true
        }
    }

    /// The route shown to the user after a network block; nil when the stream came the normal way.
    var blockedNetworkRoute: BlockedNetworkRoute? {
        switch stream {
        case .av1(tvSignIn: .networkBlock): .av1
        case .webM(let hdr, tvSignIn: .networkBlock): .vp9(hdr: hdr)
        default: nil
        }
    }

    /// Whether the item holds every height, so a quality pick caps it in place instead of
    /// reloading (a reload only accepts MP4 or YouTube's HLS).
    var capsQualityInPlace: Bool {
        switch stream {
        case .av1, .webM, .sabr: true
        case .regular, .attempt: false
        }
    }

    /// Whether the AV1 byte-range playlist plays.
    var isAV1: Bool {
        if case .av1 = stream { return true }
        return false
    }

    /// Whether the local `TrackServer` serves files that have an address each.
    var isLocallyServed: Bool {
        if case .webM = stream { return true }
        return false
    }
}
