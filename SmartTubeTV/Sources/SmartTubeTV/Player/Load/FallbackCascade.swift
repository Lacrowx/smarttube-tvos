import Foundation
import SmartTubeCore

/// One fallback client that `exhaustiveRetry` asks for a playable stream. Everything the player
/// needs to know about the client is in its `profile`: adding a client is a new case here plus
/// its profile.
enum FallbackSource: Equatable, Sendable, CaseIterable {
    case visionOS
    /// VisionOS's VP9 HLS ladder from the Google app's client.
    case iOSGoogleApp
    /// VisionOS's VP9 HLS ladder from YouTube Studio's client.
    case iOSProducer
    case androidVR
    case iOS
    /// The Android client's progressive (muxed) file: the last resort.
    case androidProgressive

    /// How the player asks this client and plays its answer.
    struct Profile: Sendable {
        /// The client's name in log labels and the HLS variant cache: "VisionOS", "AndroidVR", …
        let name: String
        /// The player request's client.
        let client: PlayerClient
        /// Whether the cascade's first pass takes the answer the load already asked for
        /// (`PlaybackViewModel.visionOSInfo(videoId:)`) instead of asking again.
        let reusesLoadAnswer: Bool
        /// The user agent its adaptive files are fetched with: they are signed for this client.
        let userAgent: String
        /// How its HLS stream is played.
        let hls: HLSHandling
        /// Whether its adaptive files play although the CDN marks them `rqh=1` (no proof-of-origin
        /// policy is defined for the client).
        let exemptFromRqh: Bool
        /// Whether its answer may go into the preload cache, which is played as an iOS answer.
        let cacheable: Bool
        /// Whether the cascade plays only its progressive (muxed) file, then tries to upgrade.
        let playsProgressiveFile: Bool
    }

    /// How a client's HLS stream is played.
    enum HLSHandling: Equatable, Sendable {
        /// The master playlist as served, fetched with `userAgent`.
        case asServed(userAgent: String)
        /// The master playlist filtered to H.264 (plus VP9 where the device decodes it) and,
        /// for H.264 only, capped at `maximumH264Height`.
        case codecFiltered(userAgent: String, maximumH264Height: Int)
    }

    var profile: Profile {
        switch self {
        case .visionOS:
            Profile(
                name: "VisionOS",
                client: .visionOS,
                reusesLoadAnswer: true,
                userAgent: InnerTubeClients.VisionOS.userAgent,
                hls: .codecFiltered(
                    userAgent: InnerTubeClients.VisionOS.userAgent,
                    maximumH264Height: InnerTubeClients.VisionOS.maximumHLSHeight),
                exemptFromRqh: false, cacheable: false, playsProgressiveFile: false)
        case .iOSGoogleApp:
            Profile(
                name: "iOSGoogleApp",
                client: .iOSGoogleApp,
                reusesLoadAnswer: false,
                userAgent: InnerTubeClients.IOSGoogleApp.userAgent,
                hls: .codecFiltered(
                    userAgent: InnerTubeClients.IOSGoogleApp.userAgent,
                    maximumH264Height: InnerTubeClients.IOSGoogleApp.maximumHLSHeight),
                exemptFromRqh: false, cacheable: false, playsProgressiveFile: false)
        case .iOSProducer:
            Profile(
                name: "iOSProducer",
                client: .iOSProducer,
                reusesLoadAnswer: false,
                userAgent: InnerTubeClients.IOSProducer.userAgent,
                hls: .codecFiltered(
                    userAgent: InnerTubeClients.IOSProducer.userAgent,
                    maximumH264Height: InnerTubeClients.IOSProducer.maximumHLSHeight),
                exemptFromRqh: false, cacheable: false, playsProgressiveFile: false)
        case .androidVR:
            Profile(
                name: "AndroidVR",
                client: .androidVR,
                reusesLoadAnswer: false,
                userAgent: InnerTubeClients.AndroidVR.userAgent,
                hls: .asServed(userAgent: InnerTubeClients.iOS.userAgent),
                exemptFromRqh: true, cacheable: false, playsProgressiveFile: false)
        case .iOS:
            Profile(
                name: "iOS",
                client: .iOS,
                reusesLoadAnswer: false,
                userAgent: InnerTubeClients.iOS.userAgent,
                hls: .asServed(userAgent: InnerTubeClients.iOS.userAgent),
                exemptFromRqh: false, cacheable: true, playsProgressiveFile: false)
        case .androidProgressive:
            Profile(
                name: "Android",
                client: .android,
                reusesLoadAnswer: false,
                userAgent: InnerTubeClients.Android.userAgent,
                hls: .asServed(userAgent: InnerTubeClients.iOS.userAgent),
                exemptFromRqh: false, cacheable: false, playsProgressiveFile: true)
        }
    }
}

/// A client asked for a SABR stream, in the order they are asked. Every video starts with them.
enum SABRSource: String, CaseIterable, Sendable {
    case iOSGoogleApp
    case visionOS = "VisionOS"
    /// The only one YouTube answers on a blocked network. It has the surround sound as well.
    case tvSignIn = "TVSignIn"
    /// 1080p at most, but of nearly every video.
    case iOSProducer

    /// Its client is `PlayerClient.first`, whose answer is prefetched.
    static let first = SABRSource.iOSGoogleApp
}

/// The order and the stop rules of the playback fallback clients.
enum FallbackCascade {
    /// A second pass runs only after a network error; never for "no playable stream".
    static let maxPasses = 2
    /// After this many clients whose stream neither came nor was refused, the others aren't waited for either: each
    /// can take `PlaybackTuning.itemStatusTimeout`.
    static let maxSilentClients = 2

    /// The clients of one pass, in the order they are asked.
    static let sources: [FallbackSource] = [
        .visionOS, .iOSGoogleApp, .iOSProducer, .androidVR, .iOS, .androidProgressive,
    ]

    /// A blocked-network answer from any client stops the cascade at once.
    static func stopsCascade(_ error: any Error) -> Bool {
        if case APIError.ipBlocked = error { return true }
        return false
    }

    /// Whether a request failed for a network reason, which is worth another pass.
    static func isNetworkError(_ error: any Error) -> Bool {
        error is URLError
    }

    /// Whether another pass follows a failed one.
    static func runsAnotherPass(after pass: Int, sawNetworkError: Bool) -> Bool {
        sawNetworkError && pass < maxPasses
    }

    /// The status text shown under the spinner while a pass runs.
    static func statusMessage(pass: Int) -> String {
        pass == 1
            ? String(localized: "Trying alternative sources\u{2026}")
            : String(localized: "Retrying (\(pass)/\(maxPasses))\u{2026}")
    }
}
