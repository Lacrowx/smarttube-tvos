import Foundation

/// One try at playing a client's answer: which client answered, why it was asked, and the
/// stream method used. `description` is the label the device log shows for it.
struct StreamAttempt: Equatable, Sendable, CustomStringConvertible {
    /// Why the client's answer is being played.
    enum Origin: Equatable, Sendable {
        /// The load's own answer, before any fallback: "iOS", "VisionOS".
        case firstChoice
        /// A pass of the fallback cascade: "iOS[1]".
        case cascade(pass: Int)
        /// The background upgrade after the progressive file started: "muxed→upgrade/AndroidVR".
        case upgrade
    }

    /// How the answer is played.
    enum Method: Equatable, Sendable {
        /// The whole answer, each stream in turn (`tryAllStreams`).
        case anyStream
        /// The HLS master playlist: "/HLS".
        case hls
        /// An HLS playlist the preload cache received while the composition ran: "/HLS-late".
        case lateHLS
        /// Separate video and audio files composed into one item. Labelled like the whole
        /// answer; its log lines add "/adaptive".
        case composition
        /// The progressive (muxed) file: "/muxed".
        case muxed
        /// AV1 files as an HLS playlist of byte ranges: "/AV1".
        case av1
    }

    let source: FallbackSource
    let origin: Origin
    let method: Method

    init(_ source: FallbackSource, _ origin: Origin, _ method: Method = .anyStream) {
        self.source = source
        self.origin = origin
        self.method = method
    }

    var profile: FallbackSource.Profile { source.profile }

    /// The same answer played with `method`.
    func using(_ method: Method) -> StreamAttempt { StreamAttempt(source, origin, method) }

    /// The HLS playlist the preload cache received while this attempt's composition ran. The
    /// cache holds iOS answers, so it plays with the iOS profile whichever client this one is.
    var lateHLS: StreamAttempt { StreamAttempt(.iOS, origin, .lateHLS) }

    /// Whether this attempt plays an HLS playlist.
    var isHLS: Bool { method == .hls || method == .lateHLS }

    /// The key of the client's variants in `HLSManifestCache`: one client's signed variant
    /// playlists are never offered to another client.
    var manifestCacheSource: String { profile.name }

    var description: String {
        let name = profile.name
        let answer: String
        switch origin {
        case .firstChoice: answer = name
        case .cascade(let pass): answer = profile.playsProgressiveFile ? "\(name)[\(pass)]/muxed" : "\(name)[\(pass)]"
        case .upgrade: answer = "muxed→upgrade/\(name)"
        }
        switch method {
        case .anyStream, .composition: return answer
        case .hls: return "\(answer)/HLS"
        case .lateHLS: return "\(answer)/HLS-late"
        case .muxed: return "\(answer)/muxed"
        case .av1: return "\(answer)/AV1"
        }
    }
}
