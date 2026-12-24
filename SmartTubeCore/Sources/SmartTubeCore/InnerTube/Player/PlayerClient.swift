/// A client the app can ask for a video's streams.
public enum PlayerClient: Hashable, Sendable {
    case iOS
    case visionOS
    /// The Google app for iOS. Like `iOSProducer`, its HLS manifest has VP9 up to 2160p (SDR and HDR)
    /// plus H.264 up to 1080p, without a PO token or the player script.
    case iOSGoogleApp
    /// YouTube Studio for iOS.
    case iOSProducer
    /// The Google app for Android, for a video's surround sound.
    case androidGoogleApp
    /// The Oculus app. Asked for `HTML5_PREF_WANTS` it answers with an HLS manifest; without, with
    /// SABR only, which AVPlayer can't play.
    case androidVR
    /// Its files are signed for the Android user agent and, unlike the TV client's, need no cookies.
    case android

    // With the TV sign-in, also on a network YouTube bot-checks: adaptive formats with direct or
    // scrambled URLs up to 2160p (AV1 and VP9). Their `n` and signature are solved with the player
    // script whose timestamp is sent.

    /// Throws `notAuthenticated` without a TV sign-in, as `tvDowngraded` does.
    case tvSamsung(signatureTimestamp: Int)
    /// The generic Cobalt client, the second identity: it takes the `tcl` player script.
    case tvDowngraded(signatureTimestamp: Int)
    /// `tvSamsung` as a current `version` of YouTube's TV app: SABR only, surround sound included.
    case tvSamsungSABR(version: String, signatureTimestamp: Int)

    /// Whom every video asks for its SABR stream first, so its answer is the one to prefetch.
    public static let first = PlayerClient.iOSGoogleApp

    var profile: ClientProfile {
        switch self {
        case .iOS: .iOS
        case .visionOS: .visionOS
        case .iOSGoogleApp: .iOSGoogleApp
        case .iOSProducer: .iOSProducer
        case .androidGoogleApp: .androidGoogleApp
        case .androidVR: .androidVR
        case .android: .android
        case .tvSamsung: .tvSamsung
        case .tvDowngraded: .tvDowngraded
        case .tvSamsungSABR(let version, _): .tvSamsungSABR(version: version)
        }
    }

    /// The player script its scrambled streams are solved with; nil for a client that has none.
    var signatureTimestamp: Int? {
        switch self {
        case .tvSamsung(let timestamp), .tvDowngraded(let timestamp), .tvSamsungSABR(_, let timestamp): timestamp
        default: nil
        }
    }

    var isSignedIn: Bool { signatureTimestamp != nil }

    /// Whether the request asks for HTML5 playback, as current JS-less clients do.
    var wantsHTML5: Bool { self != .iOS && self != .android }
}
