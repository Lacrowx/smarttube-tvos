import Foundation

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

    /// The answer for playing its `sabr` stream: without the HLS stream, which whoever finds one would play.
    public var onlySABR: PlayerInfo {
        var info = self
        info.hlsURL = nil
        return info
    }

    /// The answer for playing its other streams.
    public var withoutSABR: PlayerInfo {
        var info = self
        info.sabr = nil
        info.formats = formats.filter { $0.url != nil }
        return info
    }

    /// Whether the player gets at the file.
    func canLoad(_ format: VideoFormat) -> Bool { format.url != nil || sabr != nil }

    /// HLS if present (AVPlayer switches quality and audio tracks itself), else a muxed MP4.
    public var preferredStreamURL: URL? { hlsURL ?? bestMuxedDownloadURL }

    /// The best direct MP4 URL with video and audio in one file (muxed), for the progressive route.
    public var bestMuxedDownloadURL: URL? { Self.best(mp4Files(muxed: true)) }

    /// Best adaptive video-only MP4 URL.
    /// Used together with bestAdaptiveAudioURL for the merge fallback.
    public var bestAdaptiveVideoURL: URL? { Self.best(mp4Files(muxed: false)) }

    /// The MP4 files with an address that have a picture. Muxed ones list two codecs (`avc1.42001E, mp4a.40.2`),
    /// adaptive ones a single one.
    private func mp4Files(muxed: Bool) -> [VideoFormat] {
        formats.filter {
            $0.mimeType.hasPrefix("video/mp4") && $0.mimeType.contains(", ") == muxed && $0.url != nil
        }
    }

    private static func best(_ files: [VideoFormat]) -> URL? {
        files.max { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }?.url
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

    /// Whether every adaptive video file has the TV client's address (`c=TVHTML5`). AVPlayer can't open what those
    /// send: loading their tracks stalls for 60 s and then fails (-11828).
    public var hasOnlyTVClientFiles: Bool {
        allAdaptiveVideos { $0.contains("c=TVHTML5") }
    }

    /// Whether every adaptive video file has `rqh=1` in its address: the CDN then asks for what URLSession can't
    /// provide, and loading their tracks stalls for 8 s. AndroidVR is exempt.
    public var containsRqhAdaptiveFormats: Bool {
        allAdaptiveVideos { $0.contains("/rqh/1") || $0.contains("rqh=1") }
    }

    /// False without any.
    private func allAdaptiveVideos(_ matches: (_ address: String) -> Bool) -> Bool {
        let addresses = mp4Files(muxed: false).compactMap { $0.url?.absoluteString }
        return !addresses.isEmpty && addresses.allSatisfy(matches)
    }
}

extension PlayerInfo {
    init(
        video: Video, sabr: SABRStream, hlsURL: URL? = nil, captionTracks: [CaptionTrack],
        trackingURLs: PlaybackTrackingURLs?, endCards: [EndCard]
    ) {
        self.init(
            video: video, formats: sabr.formats.map(\.description), hlsURL: hlsURL, dashURL: nil,
            captionTracks: captionTracks, trackingURLs: trackingURLs, endCards: endCards)
        self.sabr = sabr
    }
}
