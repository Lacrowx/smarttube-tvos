import Foundation

// MARK: - LikeStatus

public enum LikeStatus: Sendable, Codable {
    case like
    case dislike
    case none
}

// MARK: - NextInfo

/// Combined result from the `/next` InnerTube endpoint.
public struct NextInfo: Sendable, Codable {
    public let relatedVideos: [Video]
    public let likeStatus: LikeStatus
    public var chapters: [Chapter]
    /// Whether the account subscribes to the video's channel, when the signed-in response says;
    /// `nil` signed out or when it doesn't (see `InnerTubeAPI.parseSubscribed`).
    public var isSubscribed: Bool?
    /// The video's like count, when the response carries one (`InnerTubeAPI.parseLikeCount`).
    public var likeCount: Int?
    /// When the video was published, when the response says (`InnerTubeAPI.parsePublishedDate`).
    public var publishedAt: Date?
    /// Loads the first page of comments (`InnerTubeAPI.fetchMoreComments(continuation:)`);
    /// nil when comments are off or the response has none.
    public var commentsContinuation: String?
    /// The description in English, as the feeds' titles are (`InnerTubeAPI.parseDescription`).
    public var description: String?
    /// The title in English, as the feeds give it (`InnerTubeAPI.parseTitle`).
    public var title: String?
    /// What YouTube suggests to the account instead of `relatedVideos`: other videos, which it marks
    /// when they are in 4K or 8K. nil signed out.
    public var accountRelatedVideos: [Video]?

    /// `accountRelatedVideos` with the setting More 4K Badges, where there are any; else `relatedVideos`.
    public func relatedVideos(moreResolutionBadges: Bool) -> [Video] {
        guard moreResolutionBadges, let accountRelatedVideos, !accountRelatedVideos.isEmpty else {
            return relatedVideos
        }
        return accountRelatedVideos
    }
}

// MARK: - Comment

/// A single top-level YouTube comment returned by the `/next` continuation endpoint.
public struct Comment: Sendable, Identifiable {
    public let id: String
    public let author: String
    public let authorAvatarURL: URL?
    public let text: String
    public let likeCount: String
    public let publishedTime: String
    public let isLiked: Bool
    /// e.g. "749"; empty when there are none.
    public var replyCount: String = ""
    /// Loads the first page of replies (`InnerTubeAPI.fetchMoreComments(continuation:)`);
    /// nil for a reply, or a comment without replies.
    public var repliesContinuation: String?
}

extension Comment {
    /// "927 likes · 9 replies", singular for one; nil when it has neither. The parser leaves a
    /// count empty when there are none.
    public var countsLine: String? {
        var parts: [String] = []
        if !likeCount.isEmpty {
            parts.append(likeCount == "1" ? String(localized: "1 like") : String(localized: "\(likeCount) likes"))
        }
        if !replyCount.isEmpty {
            parts.append(replyCount == "1" ? String(localized: "1 reply") : String(localized: "\(replyCount) replies"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// One page of top-level comments; `continuation` fetches the next.
public struct CommentsPage: Sendable {
    public let comments: [Comment]
    public let continuation: String?
}

// MARK: - EndCard

/// A YouTube end-screen card shown in the final seconds of a video.
/// Mirrors the `endscreen.endscreenRenderer.elements[].endscreenElementRenderer` shape.
public struct EndCard: Sendable, Identifiable, Codable {
    public enum Style: String, Sendable, Codable {
        case video = "VIDEO"
        case playlist = "PLAYLIST"
        case subscribe = "SUBSCRIBE"
        case channel = "CHANNEL"
        case link = "LINK"
        case unknown
    }

    public let id: String
    public let style: Style
    /// Target video ID — non-nil only for `.video` cards.
    public let videoId: String?
    public let title: String
    public let thumbnailURL: URL?
    /// Left edge position as a percentage (0–100) of the player width.
    public let left: Double
    /// Top edge position as a percentage (0–100) of the player height.
    public let top: Double
    /// Card width as a percentage (0–100) of the player width.
    public let width: Double
    /// Width-to-height aspect ratio (e.g. 1.778 for 16:9).
    public let aspectRatio: Double
    /// Timestamp (milliseconds from video start) when this card should appear.
    public let startMs: Int
    /// Timestamp (milliseconds from video start) when this card should disappear.
    public let endMs: Int
    /// The playlist a `.playlist` card opens.
    public var playlistId: String?
    /// The line under the title: a video's views, a playlist's owner.
    public var metadata: String?
}

// MARK: - PlayerInfo

/// Tracking URLs from `/player`; pinging them records the video in watch history.
public struct PlaybackTrackingURLs: Sendable {
    /// Fire once (GET) when playback begins — records the view in watch history.
    public let playbackURL: URL
    /// Fire periodically during playback and on stop — records watched intervals.
    public let watchtimeURL: URL
    /// The session of the signed-in request that got these addresses; the pings to them carry it too.
    /// nil for a signed-out answer's, which YouTube credits to nobody.
    var visitorData: String?

    public init(playbackURL: URL, watchtimeURL: URL) {
        self.playbackURL = playbackURL
        self.watchtimeURL = watchtimeURL
    }
}

public struct PlayerInfo: Sendable {
    public let video: Video
    public internal(set) var formats: [VideoFormat]
    public internal(set) var hlsURL: URL?
    public let dashURL: URL?
    public let captionTracks: [CaptionTrack]
    /// Tracking URLs for watch-history reporting; nil when unavailable (e.g. unauthenticated iOS client).
    public let trackingURLs: PlaybackTrackingURLs?
    /// End-screen cards embedded in the player response (populated for web-client fetches).
    /// Empty when the iOS client is used for primary streaming — a fallback web-client
    /// fetch is performed in PlaybackViewModel when this is empty.
    public let endCards: [EndCard]
    /// `video.isLive` is also true for the recording of a stream that has ended.
    public var isLiveNow = false
    /// Where `formats` come from when they have no addresses.
    public private(set) var sabr: SABRStream?

    /// Whether the player gets at the file.
    func canLoad(_ format: VideoFormat) -> Bool { format.url != nil || sabr != nil }

    /// HLS if present, else a muxed MP4.
    public var preferredStreamURL: URL? {
        // HLS manifest — native AVPlayer ABR, alternate audio renditions, no rqh=1 issues.
        if let hls = hlsURL { return hls }
        // Muxed (combined video+audio) MP4 — identified by two codecs separated by ", "
        // e.g. `video/mp4; codecs="avc1.42001E, mp4a.40.2"` (itag=18).
        // Adaptive video-only streams also have video/mp4 but only one codec, so the
        // `", "` check correctly excludes them (they have no audio and can't be played).
        let muxed = formats.filter {
            $0.mimeType.hasPrefix("video/mp4") && $0.mimeType.contains(", ") && $0.url != nil
        }
        return muxed.sorted { ($0.bitrate ?? 0) > ($1.bitrate ?? 0) }.first?.url
    }

    /// The best direct MP4 URL with video and audio in one file (muxed), for the progressive route.
    /// Muxed formats list two codecs separated by ", " (e.g. "avc1.xxx, mp4a.xxx"),
    /// unlike adaptive streams which have a single codec.
    /// Returns nil if no muxed MP4 with a plain URL is available.
    public var bestMuxedDownloadURL: URL? {
        let muxed = formats.filter {
            $0.mimeType.hasPrefix("video/mp4") && $0.mimeType.contains(", ") && $0.url != nil
        }
        return muxed.sorted { ($0.bitrate ?? 0) > ($1.bitrate ?? 0) }.first?.url
    }

    /// Best adaptive video-only MP4 URL (single codec, no audio).
    /// Used together with bestAdaptiveAudioURL for the merge fallback.
    public var bestAdaptiveVideoURL: URL? {
        let videoOnly = formats.filter {
            $0.mimeType.hasPrefix("video/mp4") && !$0.mimeType.contains(", ") && $0.url != nil
        }
        return videoOnly.sorted { ($0.bitrate ?? 0) > ($1.bitrate ?? 0) }.first?.url
    }

    /// Best stereo audio-only MP4 URL: the original-language track first (multi-language
    /// videos list dubs too), then the highest bitrate.
    /// Used together with bestAdaptiveVideoURL for the merge fallback.
    public var bestAdaptiveAudioURL: URL? {
        bestAdaptiveAudioFormat?.url
    }

    /// The stereo audio-only MP4 format `bestAdaptiveAudioURL` plays.
    public var bestAdaptiveAudioFormat: VideoFormat? { bestAdaptiveAudioFormat(upToChannels: 2) }

    /// The audio-only MP4 format to play on an output of `maximumChannels` channels: a track in
    /// `preferredLanguage` first, then the original-language one, then the most channels up to that, then one
    /// whose volume isn't levelled, then the highest bitrate. A video with only more channels gets those, which
    /// the player mixes down.
    public func bestAdaptiveAudioFormat(
        upToChannels maximumChannels: Int, preferredLanguage: String? = nil
    ) -> VideoFormat? {
        let playable = formats.filter { $0.isPlayableAudio && canLoad($0) }
        let fitting = playable.filter { ($0.audioChannels ?? 2) <= maximumChannels }
        return (fitting.isEmpty ? playable : fitting).max {
            Self.audioRank($0, preferredLanguage).lexicographicallyPrecedes(Self.audioRank($1, preferredLanguage))
        }
    }

    /// The audio file `bestAdaptiveAudioFormat(upToChannels:)` picks, when it has more channels than stereo.
    public func surroundSoundFormat(upToChannels maximumChannels: Int) -> VideoFormat? {
        bestAdaptiveAudioFormat(upToChannels: maximumChannels).flatMap { ($0.audioChannels ?? 2) > 2 ? $0 : nil }
    }

    /// Whether there are audio tracks in other languages than the original.
    public var isDubbed: Bool { formats.contains { $0.isPlayableAudio && $0.isOriginalAudio == false } }

    /// Whether the video has audio in several languages, but this answer none in `language`: not every client is
    /// told of all of them. YouTube names the language only for such a video.
    public func lacksAudio(in language: String?) -> Bool {
        guard let language else { return false }
        let tracks = formats.filter { $0.isPlayableAudio && $0.isOriginalAudio != nil }
        return !tracks.isEmpty
            && tracks.allSatisfy {
                $0.audioLanguage?.audioFit(for: language, isOriginal: $0.isOriginalAudio == true) ?? 0 == 0
            }
    }

    /// A copy with the video files of `other`, another answer for the same video, beside its own audio.
    public func takingVideoFiles(of other: PlayerInfo) -> PlayerInfo {
        var paired = self
        paired.formats =
            other.formats.filter { $0.mimeType.hasPrefix("video/") }
            + formats.filter { $0.mimeType.hasPrefix("audio/") }
        return paired
    }

    /// Preferred language, original language, channels, volume, bitrate and codec, compared in that order;
    /// higher is better.
    /// At the same bitrate Dolby Digital Plus comes before Dolby Digital, as the newer codec:
    /// YouTube serves both as 5.1 at 384 kbit/s.
    private static func audioRank(_ format: VideoFormat, _ preferredLanguage: String?) -> [Int] {
        let preferred = preferredLanguage.flatMap { wanted in
            format.audioLanguage?.audioFit(for: wanted, isOriginal: format.isOriginalAudio == true)
        }
        let language =
            switch format.isOriginalAudio {
            case true: 2
            case nil: 1
            case false: 0
            }
        let isEAC3 = DASHToHLS.codecs(fromMimeType: format.mimeType) == "ec-3" ? 1 : 0
        let volume = format.isVolumeLevelled ? 0 : 1
        return [preferred ?? 0, language, format.audioChannels ?? 2, volume, format.bitrate ?? 0, isEAC3]
    }

    /// AV1 video-only MP4 formats from `minimumHeight` up to `maximumHeight` (`nil` = up to 4K),
    /// one per height (best fps, then bitrate), tallest first — the variant ladder for the
    /// tvOS DASH→HLS AV1 item so AVPlayer can still switch quality with bandwidth. Without
    /// `allowsHDR` the HDR (PQ/HLG) formats are left out before choosing one per height, so an
    /// SDR display keeps the SDR format of a height that also has an HDR one.
    public func av1VideoLadder(minimumHeight: Int = 480, maximumHeight: Int?, allowsHDR: Bool = true) -> [VideoFormat] {
        let candidates = formats.filter {
            $0.mimeType.hasPrefix("video/mp4") && $0.mimeType.contains("av01") && canLoad($0)
                && $0.height >= minimumHeight && $0.height <= (maximumHeight ?? .max) && !$0.exceeds4K
                && (allowsHDR
                    || DASHToHLS.codecs(fromMimeType: $0.mimeType).map(DASHToHLS.videoRange(fromCodecs:)) == "SDR")
        }
        return Self.bestPerHeight(candidates)
    }

    /// H.264 video-only MP4 formats up to `maximumHeight` (`nil` = any), chosen and sorted in the same way. Every
    /// video has them, an old one only in 240p.
    public func h264VideoLadder(minimumHeight: Int = 240, maximumHeight: Int?) -> [VideoFormat] {
        Self.bestPerHeight(
            formats.filter {
                $0.mimeType.hasPrefix("video/mp4") && $0.mimeType.contains("avc1") && !$0.mimeType.contains(", ")
                    && canLoad($0) && $0.height >= minimumHeight && $0.height <= (maximumHeight ?? .max)
            })
    }

    static func bestPerHeight(_ formats: [VideoFormat]) -> [VideoFormat] {
        Dictionary(grouping: formats, by: \.height).values
            .compactMap { group in group.max { ($0.fps, $0.bitrate ?? 0) < ($1.fps, $1.bitrate ?? 0) } }
            .sorted { $0.height > $1.height }
    }

    /// Returns `true` when all adaptive video-only MP4 formats are SABR streams
    /// (signed by TVHTML5, identified by `c=TVHTML5` in the URL).
    /// SABR URLs serve binary UMP protocol data — `AVURLAsset.loadTracks` stalls 60 s
    /// then returns `-11828 ("Cannot Open")`. When `true`, adaptive composition is skipped
    /// and the next fallback client is tried.
    public var containsSabrFormats: Bool {
        let adaptiveVideos = formats.filter {
            $0.mimeType.hasPrefix("video/mp4") && !$0.mimeType.contains(", ") && $0.url != nil
        }
        guard !adaptiveVideos.isEmpty else { return false }
        return adaptiveVideos.allSatisfy {
            $0.url?.absoluteString.contains("c=TVHTML5") == true
        }
    }

    /// Returns `true` when all adaptive video-only MP4 formats have `rqh=1` CDN enforcement
    /// in their URL. These streams trigger an 8-second `AVURLAsset.loadTracks` timeout on
    /// the CDN's byte-range probe because rqh=1 requires auth that URLSession cannot provide.
    /// Same class of stall as SABR but shorter timeout. When `true`, adaptive composition
    /// is skipped (except for AndroidVR, which is exempt) and the next fallback client is tried.
    public var containsRqhAdaptiveFormats: Bool {
        let adaptiveVideos = formats.filter {
            $0.mimeType.hasPrefix("video/mp4") && !$0.mimeType.contains(", ") && $0.url != nil
        }
        guard !adaptiveVideos.isEmpty else { return false }
        return adaptiveVideos.allSatisfy {
            guard let urlStr = $0.url?.absoluteString else { return false }
            return urlStr.contains("/rqh/1") || urlStr.contains("rqh=1")
        }
    }

}

// MARK: - APIError

public enum APIError: LocalizedError {
    case httpError(Int)
    case decodingError(String)
    case notAuthenticated
    case unavailable(String)
    case invalidURL(String)
    /// Thrown when YouTube's `/player` response indicates the request was blocked due to
    /// the source IP address (VPN, proxy, shared datacenter IP). The associated value is
    /// the raw `playabilityStatus.reason` string from the response.
    case ipBlocked(String)
    /// Thrown when the video is age-restricted or otherwise requires the user to sign in
    /// before it can be played. Unlike `unavailable`, retrying with the same credentials
    /// will not succeed — the user must authenticate first.
    case signInRequired

    public var errorDescription: String? {
        switch self {
        case .httpError(let code): return String(localized: "HTTP error \(code)")
        case .decodingError(let msg): return String(localized: "Decoding error: \(msg)")
        case .notAuthenticated: return String(localized: "You are not signed in")
        case .unavailable(let reason): return reason
        case .invalidURL(let endpoint): return String(localized: "Could not build URL for endpoint: \(endpoint)")
        case .ipBlocked:
            return
                String(
                    localized:
                        "YouTube is temporarily blocking this network. Disable your VPN, try a different VPN server, or wait a few minutes and retry."
                )
        case .signInRequired:
            return String(localized: "This video is age-restricted or requires sign in to watch.")
        }
    }

    /// YouTube answered "OK" but none of the formats has a URL this client can play.
    static let missingStreamURLs = APIError.unavailable(missingStreamURLsReason)
    private static let missingStreamURLsReason = String(
        localized: "YouTube sent no playable stream for this video. Try again.")

    public var isMissingStreamURLs: Bool {
        if case .unavailable(Self.missingStreamURLsReason) = self { true } else { false }
    }
}

// MARK: - Safe array subscript

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

extension PlayerInfo {
    init(
        video: Video, sabr: SABRStream, captionTracks: [CaptionTrack], trackingURLs: PlaybackTrackingURLs?,
        endCards: [EndCard]
    ) {
        self.init(
            video: video, formats: sabr.formats.map(\.description), hlsURL: nil, dashURL: nil,
            captionTracks: captionTracks, trackingURLs: trackingURLs, endCards: endCards)
        self.sabr = sabr
    }
}
