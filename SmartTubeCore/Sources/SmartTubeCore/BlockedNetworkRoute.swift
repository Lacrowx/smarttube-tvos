import Foundation

/// How the current video plays after YouTube bot-checked the network and the stream came
/// through the TV sign-in. Shown to the user so a blocked network is visible.
public enum BlockedNetworkRoute: Sendable, Equatable {
    /// The adaptive AV1 formats, played as HLS byte ranges.
    case av1
    /// The adaptive VP9 WebM files, repackaged to fragmented-MP4 HLS.
    case vp9(hdr: Bool)

    /// The stream, e.g. `VP9 HDR (WebM → HLS)`.
    public var label: String {
        switch self {
        case .av1: "AV1"
        case .vp9(let hdr): "VP9\(hdr ? " HDR" : "") (WebM → HLS)"
        }
    }

    /// The message shown when playback starts on this route.
    public var notice: String {
        String(localized: "Network blocked by YouTube · playing with the TV sign-in: \(label)")
    }
}
