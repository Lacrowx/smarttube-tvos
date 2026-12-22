import Foundation

// MARK: - InnerTubeClients
//
// Single source of truth for YouTube InnerTube client identifiers and versions.
// Used by InnerTubeAPI (request bodies + headers) and AuthService (TV context body).

public enum InnerTubeClients {

    public enum Web {
        public static let name = "WEB"
        public static let nameID = "1"
        public static let version = "2.20260708.00.00"
        public static let userAgent =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    }

    public enum iOS {
        public static let name = "iOS"
        public static let nameID = "5"
        public static let version = "21.26.4"
        /// Returns the running iOS version formatted as "MAJOR_MINOR_PATCH" (or "MAJOR_MINOR"
        /// when the patch is 0). Dynamically derived from ProcessInfo so the User-Agent always
        /// reflects the actual device OS — prevents YouTube from rejecting requests sent from
        /// devices running iOS versions newer than the hardcoded string.
        public static var currentOSVersionString: String {
            let v = ProcessInfo.processInfo.operatingSystemVersion
            return v.patchVersion == 0
                ? "\(v.majorVersion)_\(v.minorVersion)"
                : "\(v.majorVersion)_\(v.minorVersion)_\(v.patchVersion)"
        }
        public static var userAgent: String {
            "com.google.ios.youtube/\(version) (iPhone16,2; U; CPU iOS \(currentOSVersionString) like Mac OS X;)"
        }
    }

    /// Android client — a playback fallback. CDN URLs signed by the Android client
    /// load with just the Android UA; no session cookies or PO tokens required.
    /// Exact params from yt-dlp to avoid YouTube bot detection / HTTP 400.
    public enum Android {
        public static let name = "ANDROID"
        public static let nameID = "3"
        public static let version = "21.26.364"
        public static let androidSdkVersion = 30  // Android 11
        public static let userAgent = "com.google.android.youtube/\(version) (Linux; U; Android 11) gzip"
    }

    /// Android VR client (Oculus Quest identity) — used as an unauthenticated fallback
    /// for audio-only mode. Per yt-dlp research (May 2026), this client does not require
    /// a Proof-of-Origin (PO) token for adaptive streams. Monitor for future enforcement.
    /// Note: clientVersion must not exceed 1.65 — higher versions return SABR streams only.
    public enum AndroidVR {
        public static let name = "ANDROID_VR"
        public static let nameID = "28"
        public static let version = "1.65.10"
        // eureka-user build string matches yt-dlp's android_vr UA exactly (May 2026).
        public static let userAgent =
            "com.google.android.apps.youtube.vr.oculus/\(version) (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"
    }

    /// visionOS client — current yt-dlp's first-choice JS-less client.
    /// Unlike Android/iOS/WEB, its current upstream policy does not require a GVS
    /// PO token. It is useful on tvOS because both platforms use Apple media codecs.
    public enum VisionOS {
        public static let name = "VISIONOS"
        public static let nameID = "101"
        public static let version = "1.02"
        public static let userAgent =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        /// Higher HLS tiers are currently VP9/AV1; tvOS AVFoundation needs the
        /// H.264 ladder, which tops out at 1080p for this client.
        public static let maximumHLSHeight = 1080
    }

    /// YouTube Studio for iOS, as yt-dlp's `ios_producer`: no PO token and no player script.
    /// Its HLS manifest URL asks for the H.264-only codec set (`dover/11`, up to 1080p), but
    /// `dover` is not one of the URL's signed parameters, and VisionOS's value adds VP9 up to
    /// 2160p, SDR and HDR (observed 2026-12-14).
    public enum IOSProducer {
        public static let name = "IOS_PRODUCER"
        public static let nameID = "92"
        public static let version = "0.147.945"
        public static let osVersion = "18.3.2.22D82"
        public static let userAgent =
            "com.google.ios.youtubeproducer/\(version) (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
        /// Its H.264 HLS ladder tops out at 1080p.
        public static let maximumHLSHeight = 1080

        /// `url` asking for VisionOS's codec set (`dover/13`); nil when it names none.
        public static func vp9ManifestURL(_ url: URL) -> URL? {
            let string = url.absoluteString
            guard let range = string.range(of: #"/dover/\d+/"#, options: .regularExpression) else { return nil }
            return URL(string: string.replacingCharacters(in: range, with: "/dover/13/"))
        }
    }

    /// The YouTube player inside the Google app for iOS. Its HLS manifest has VisionOS's ladder
    /// (VP9 up to 2160p, SDR and HDR, plus H.264 up to 1080p); it sends no direct adaptive URLs.
    /// The accepted versions follow the Google app's releases (439.0–457.0 on 2026-12-14).
    /// YouTube ignores the client-name header, so `/player` is asked without it.
    public enum IOSGoogleApp {
        public static let name = "IOS_GOOGLE_APP"
        public static let nameID = "106"
        public static let version = "457.0"
        public static let osVersion = "18.5"
        public static let userAgent =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) GSA/\(version) Mobile/15E148 Safari/604.1"
        /// Its H.264 HLS ladder tops out at 1080p.
        public static let maximumHLSHeight = 1080
    }

    /// The Google app for Android, asked for a video's sound only: signed out it lists the surround sound, but no
    /// picture above 30 fps or in HDR. YouTube accepts few of its versions: 17.26 to 17.31 (observed 2026-12-23).
    public enum AndroidGoogleApp {
        public static let name = "ANDROID_GOOGLE_APP"
        public static let nameID = "105"
        public static let version = "17.31"
        public static let osVersion = "14"
        public static let androidSdkVersion = 34
        public static let userAgent =
            "Mozilla/5.0 (Linux; Android \(osVersion); Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/120.0.0.0 Mobile Safari/537.36 GSA/\(version)"
    }

    /// Mobile web client (YouTube m.youtube.com, iPad Safari). Only its browser user agent
    /// is still used.
    public enum MWEB {
        public static let userAgent =
            "Mozilla/5.0 (iPad; CPU OS 16_7_10 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1,gzip(gfe)"
    }

    /// The macOS Safari user agent of yt-dlp's `web_safari` client. Only the user agent is
    /// still used: for the watch page that seeds the VisionOS session and for the CDN
    /// readiness checks.
    public enum WebSafari {
        public static let userAgent =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15,gzip(gfe)"
    }

    public enum TV {
        public static let name = "TVHTML5"
        public static let nameID = "7"
        // Version 7.x (standard Cobalt TV client) — used for browse AND authenticated player.
        // Tested yt-dlp tv_downgraded 5.20260114 for player: returns HLS=false (same as 7.x),
        // and 5.x breaks the /browse home-feed endpoint (HTTP 400). No benefit to 5.x here.
        public static let version = "7.20260707.07.00"
    }

    /// TVHTML5 with a Samsung TV identity — mirrors yt-dlp's `tv_samsung` client. With the TV sign-in it still
    /// returns adaptive formats with direct URLs up to 2160p on a network YouTube bot-checks, and the CDN serves
    /// them without a PO token (observed 2026-11-27).
    /// This device identity gets the regular player script, so the 5-digit `signatureTimestamp`
    /// is accepted; other TVHTML5 identities answer "The page needs to be reloaded".
    public enum TVSamsung {
        public static let name = TV.name
        public static let nameID = TV.nameID
        public static let version = "5.20260707"
        public static let deviceMake = "Samsung"
        public static let deviceModel = "UKS9800"
        public static let osName = "Tizen"
        public static let osVersion = "2.4.0"
        public static let userAgent =
            "Mozilla/5.0 (SMART-TV; Linux; Tizen 2.4.0) AppleWebKit/538.1 (KHTML, like Gecko) Version/2.4.0 TV Safari/538.1"
    }

    /// TVHTML5 with a generic Cobalt identity — mirrors yt-dlp's `tv_downgraded` client, its
    /// default for signed-in users since December 2026. Gets the `tcl` player script, so it
    /// needs that script's 8-digit `signatureTimestamp` and its `n` solutions.
    public enum TVDowngraded {
        public static let name = TV.name
        public static let nameID = TV.nameID
        public static let version = TVSamsung.version
        public static let userAgent = "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version"
    }

    /// Maximum number of videos fetched per shelf/related-videos request.
    public static let maxVideoResults = 20
}
