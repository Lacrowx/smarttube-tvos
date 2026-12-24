import Foundation

// MARK: - ClientProfile
//
// Everything one InnerTube client sends besides the endpoint and body: its context, host, API
// key, headers and how it is signed in. `InnerTubeAPI.send(profile:endpoint:body:)` builds every
// request from one of these, so a client is described in one place.

struct ClientProfile: Sendable {

    enum Auth: Sendable {
        /// Never carries the TV sign-in.
        case none
        /// Needs the TV sign-in (Bearer, no API key); throws `notAuthenticated` without one.
        case required
    }

    /// A value of the context's `client` object.
    enum ContextValue: Sendable {
        case string(String)
        case int(Int)

        var json: Any {
            switch self {
            case .string(let value): value
            case .int(let value): value
            }
        }
    }

    /// Log label, e.g. `TV` or `AndroidVR`.
    let label: String
    let baseURL: URL
    /// Sent as `?key=` unless the request carries a Bearer token.
    let apiKey: String?
    /// Adds `prettyPrint=false` after the key.
    let compactResponse: Bool
    /// User agent, client name and version, Origin.
    let headers: [String: String]
    /// Sends its `visitorData` as `X-Goog-Visitor-Id`.
    let sendsVisitorIdHeader: Bool
    let auth: Auth
    let client: [String: ContextValue]

    var context: [String: Any] { ["client": client.mapValues(\.json)] }

    // MARK: - Hosts and keys

    static let webBaseURL = URL(string: "https://www.youtube.com/youtubei/v1")!
    static let googleAPIsBaseURL = URL(string: "https://youtubei.googleapis.com/youtubei/v1")!
    // Public InnerTube API key embedded in YouTube's own web client JS — not a developer secret.
    // nosec: false positive — this key is published by Google in youtube.com/s/player JS.
    static let webAPIKey = "AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8"  // gitleaks:allow
    // The TV/Android key yt-dlp sends with android_vr. nosec: published in yt-dlp.
    static let tvAPIKey = "AIzaSyDCU8mBbAkSfXX4txZFpEpPEBoAOUMCxkU"  // gitleaks:allow
    private static let origin = "https://www.youtube.com"

    private static func clientHeaders(nameID: String, version: String) -> [String: String] {
        ["X-YouTube-Client-Name": nameID, "X-YouTube-Client-Version": version]
    }

    private static func locale(_ name: String, _ version: String) -> [String: ContextValue] {
        ["hl": .string("en"), "gl": .string("US"), "clientName": .string(name), "clientVersion": .string(version)]
    }

    // MARK: - Profiles

    /// WEB on www.youtube.com: signed-out feeds, search, channels, `/next`. Rejects the TV sign-in.
    static let web = ClientProfile(
        label: "WEB", baseURL: webBaseURL, apiKey: webAPIKey, compactResponse: false,
        headers: clientHeaders(nameID: InnerTubeClients.Web.nameID, version: InnerTubeClients.Web.version)
            .merging(["Origin": origin]) { $1 },
        sendsVisitorIdHeader: false, auth: .none,
        client: locale(InnerTubeClients.Web.name, InnerTubeClients.Web.version))

    /// TVHTML5 on youtubei.googleapis.com: every signed-in request. The TV device-code token is
    /// bound to this client.
    static let tv = ClientProfile(
        label: "TV", baseURL: googleAPIsBaseURL, apiKey: webAPIKey, compactResponse: false,
        headers: clientHeaders(nameID: InnerTubeClients.TV.nameID, version: InnerTubeClients.TV.version),
        sendsVisitorIdHeader: false, auth: .required,
        client: locale(InnerTubeClients.TV.name, InnerTubeClients.TV.version))

    /// iOS `/player`: c=iOS stream URLs and an HLS manifest. `osVersion` is the running OS so
    /// YouTube's version check accepts it.
    static var iOS: ClientProfile {
        typealias Client = InnerTubeClients.iOS
        var client = locale(Client.name, Client.version)
        client["deviceMake"] = .string("Apple")
        client["deviceModel"] = .string("iPhone16,2")
        client["osName"] = .string("iPhone")
        client["osVersion"] = .string(Client.currentOSVersionString.replacingOccurrences(of: "_", with: "."))
        client["clientScreen"] = .string("WATCH")
        return ClientProfile(
            label: "iOS", baseURL: googleAPIsBaseURL, apiKey: webAPIKey, compactResponse: false,
            headers: clientHeaders(nameID: Client.nameID, version: Client.version)
                .merging(["User-Agent": Client.userAgent]) { $1 },
            sendsVisitorIdHeader: false, auth: .none, client: client)
    }

    /// Android `/player` (the progressive fallback). Exact context from yt-dlp's android client.
    static let android: ClientProfile = {
        typealias Client = InnerTubeClients.Android
        var client = locale(Client.name, Client.version)
        client["androidSdkVersion"] = .int(Client.androidSdkVersion)
        client["osName"] = .string("Android")
        client["osVersion"] = .string("11")
        return ClientProfile(
            label: "Android", baseURL: googleAPIsBaseURL, apiKey: webAPIKey, compactResponse: false,
            headers: clientHeaders(nameID: Client.nameID, version: Client.version)
                .merging(["User-Agent": Client.userAgent]) { $1 },
            sendsVisitorIdHeader: false, auth: .none, client: client)
    }()

    /// Android VR (Oculus Quest) `/player` on www.youtube.com, as yt-dlp's `android_vr` sends it:
    /// the TV key, an Origin header, `X-Goog-Visitor-Id`, and a context with the user agent in it
    /// and no hl/gl. Versions above 1.65 get SABR-only streams.
    static let androidVR: ClientProfile = {
        typealias Client = InnerTubeClients.AndroidVR
        let client: [String: ContextValue] = [
            "clientName": .string(Client.name), "clientVersion": .string(Client.version),
            "deviceMake": .string("Oculus"), "deviceModel": .string("Quest 3"), "androidSdkVersion": .int(32),
            "userAgent": .string(Client.userAgent), "osName": .string("Android"), "osVersion": .string("12L"),
        ]
        return ClientProfile(
            label: "AndroidVR", baseURL: webBaseURL, apiKey: tvAPIKey, compactResponse: true,
            headers: clientHeaders(nameID: Client.nameID, version: Client.version)
                .merging(["User-Agent": Client.userAgent, "Origin": origin]) { $1 },
            sendsVisitorIdHeader: true, auth: .none, client: client)
    }()

    /// visionOS `/player` mirrored from yt-dlp: www.youtube.com, the web key, client 101 headers,
    /// no sign-in. Its identity is fixed, not the running platform.
    static let visionOS: ClientProfile = {
        typealias Client = InnerTubeClients.VisionOS
        let client: [String: ContextValue] = [
            "clientName": .string(Client.name), "clientVersion": .string(Client.version),
            "deviceMake": .string("Apple"), "deviceModel": .string("RealityDevice17,1"),
            "userAgent": .string(Client.userAgent), "osName": .string("visionOS"),
            "osVersion": .string("26.5.23O471"),
        ]
        return ClientProfile(
            label: "VisionOS", baseURL: webBaseURL, apiKey: webAPIKey, compactResponse: true,
            headers: clientHeaders(nameID: Client.nameID, version: Client.version)
                .merging(["User-Agent": Client.userAgent, "Origin": origin]) { $1 },
            sendsVisitorIdHeader: true, auth: .none, client: client)
    }()

    /// YouTube Studio for iOS `/player` on www.youtube.com, no sign-in.
    static let iOSProducer: ClientProfile = {
        typealias Client = InnerTubeClients.IOSProducer
        let client: [String: ContextValue] = [
            "clientName": .string(Client.name), "clientVersion": .string(Client.version),
            "deviceMake": .string("Apple"), "deviceModel": .string("iPhone16,2"),
            "osName": .string("iPhone"), "osVersion": .string(Client.osVersion),
        ]
        return ClientProfile(
            label: "iOSProducer", baseURL: webBaseURL, apiKey: webAPIKey, compactResponse: true,
            headers: clientHeaders(nameID: Client.nameID, version: Client.version)
                .merging(["User-Agent": Client.userAgent, "Origin": origin]) { $1 },
            sendsVisitorIdHeader: true, auth: .none, client: client)
    }()

    /// The Google app for iOS `/player` on www.youtube.com, no sign-in.
    static let iOSGoogleApp: ClientProfile = {
        typealias Client = InnerTubeClients.IOSGoogleApp
        let client: [String: ContextValue] = [
            "clientName": .string(Client.name), "clientVersion": .string(Client.version),
            "deviceMake": .string("Apple"), "deviceModel": .string("iPhone16,2"),
            "osName": .string("iPhone"), "osVersion": .string(Client.osVersion),
        ]
        return ClientProfile(
            label: "iOSGoogleApp", baseURL: webBaseURL, apiKey: webAPIKey, compactResponse: true,
            headers: ["User-Agent": Client.userAgent, "Origin": origin],
            sendsVisitorIdHeader: true, auth: .none, client: client)
    }()

    /// The Google app for Android `/player` on www.youtube.com, no sign-in.
    static let androidGoogleApp: ClientProfile = {
        typealias Client = InnerTubeClients.AndroidGoogleApp
        let client: [String: ContextValue] = [
            "clientName": .string(Client.name), "clientVersion": .string(Client.version),
            "deviceMake": .string("Google"), "deviceModel": .string("Pixel 8"),
            "androidSdkVersion": .int(Client.androidSdkVersion), "osName": .string("Android"),
            "osVersion": .string(Client.osVersion),
        ]
        return ClientProfile(
            label: "androidGoogleApp", baseURL: webBaseURL, apiKey: webAPIKey, compactResponse: true,
            headers: ["User-Agent": Client.userAgent, "Origin": origin],
            sendsVisitorIdHeader: true, auth: .none, client: client)
    }()

    /// TVHTML5 with a Samsung TV identity and the TV sign-in, on youtubei.googleapis.com. No
    /// Origin: googleapis.com answers 400 to a Bearer request that carries one.
    static let tvSamsung = tvSamsung(label: "TVSamsung", version: InnerTubeClients.TVSamsung.version)

    /// The same with a current `version`, which gets the video's files over SABR only.
    static func tvSamsungSABR(version: String) -> ClientProfile { tvSamsung(label: "TVSamsungSABR", version: version) }

    private static func tvSamsung(label: String, version: String) -> ClientProfile {
        typealias Client = InnerTubeClients.TVSamsung
        var client = locale(Client.name, version)
        client["deviceMake"] = .string(Client.deviceMake)
        client["deviceModel"] = .string(Client.deviceModel)
        client["osName"] = .string(Client.osName)
        client["osVersion"] = .string(Client.osVersion)
        client["userAgent"] = .string(Client.userAgent)
        return ClientProfile(
            label: label, baseURL: googleAPIsBaseURL, apiKey: nil, compactResponse: false,
            headers: clientHeaders(nameID: Client.nameID, version: version)
                .merging(["User-Agent": Client.userAgent]) { $1 },
            sendsVisitorIdHeader: false, auth: .required, client: client)
    }

    /// TVHTML5 with a generic Cobalt identity and the TV sign-in, on youtubei.googleapis.com.
    static let tvDowngraded: ClientProfile = {
        typealias Client = InnerTubeClients.TVDowngraded
        var client = locale(Client.name, Client.version)
        client["userAgent"] = .string(Client.userAgent)
        return ClientProfile(
            label: "TVDowngraded", baseURL: googleAPIsBaseURL, apiKey: nil, compactResponse: false,
            headers: clientHeaders(nameID: Client.nameID, version: Client.version)
                .merging(["User-Agent": Client.userAgent]) { $1 },
            sendsVisitorIdHeader: false, auth: .required, client: client)
    }()
}
