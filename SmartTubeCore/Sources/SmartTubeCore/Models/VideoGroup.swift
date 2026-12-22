import Foundation

// MARK: - VideoGroup

/// A named collection of videos.
public struct VideoGroup: Identifiable, Sendable {
    public let id: UUID
    public var title: String?
    public var videos: [Video]
    public var nextPageToken: String?
    /// How this group should be laid out in the UI.
    /// `.row` renders as a horizontal scrolling shelf (home feed rows);
    /// `.grid` renders as the default adaptive vertical grid.
    public var layout: Layout
    /// Search results only: the channels and playlists among them.
    public var channels: [Channel] = []
    public var playlists: [PlaylistInfo] = []

    var isEmpty: Bool { videos.isEmpty && channels.isEmpty && playlists.isEmpty }

    public enum Layout: Sendable {
        case grid
        case row
    }

    public init(
        id: UUID = UUID(),
        title: String? = nil,
        videos: [Video] = [],
        nextPageToken: String? = nil,
        layout: Layout = .grid
    ) {
        self.id = id
        self.title = title
        self.videos = videos
        self.nextPageToken = nextPageToken
        self.layout = layout
    }
}

// MARK: - Channel

public struct Channel: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var title: String
    public var description: String?
    public var thumbnailURL: URL?
    public var subscriberCount: String?
    public var isSubscribed: Bool
    /// The wide channel art, when the channel page has one.
    public var bannerURL: URL?

    public init(
        id: String,
        title: String,
        description: String? = nil,
        thumbnailURL: URL? = nil,
        subscriberCount: String? = nil,
        isSubscribed: Bool = false,
        bannerURL: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.thumbnailURL = thumbnailURL
        self.subscriberCount = subscriberCount
        self.isSubscribed = isSubscribed
        self.bannerURL = bannerURL
    }
}

extension [Video] {
    /// With `channel` filled in where a video names none: the cards of a channel's Videos tab don't.
    func named(after channel: Channel) -> [Video] {
        map { video in
            guard video.channelTitle.isEmpty else { return video }
            var named = video
            named.channelTitle = channel.title
            named.channelId = video.channelId ?? channel.id
            return named
        }
    }
}

// MARK: - PlaylistInfo

public struct PlaylistInfo: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var title: String
    public var videoCount: Int?
    public var thumbnailURL: URL?

    public init(id: String, title: String, videoCount: Int? = nil, thumbnailURL: URL? = nil) {
        self.id = id
        self.title = title
        self.videoCount = videoCount
        self.thumbnailURL = thumbnailURL
    }
}

extension PlaylistInfo {
    /// The playlists every account has, under the same IDs.
    public static let watchLaterID = "WL"
    public static let likedVideosID = "LL"
}

// MARK: - VideoFormat

public struct VideoFormat: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var label: String
    public var width: Int
    public var height: Int
    public var fps: Int
    public var mimeType: String
    public var url: URL?
    public var bitrate: Int?
    /// Audio formats of multi-language videos: `true` for the creator's original track,
    /// `false` for a dub, `nil` when YouTube gives no language info (single-track videos).
    public var isOriginalAudio: Bool?
    /// Audio formats of multi-language videos: the BCP 47 code of the language; nil for an audio description.
    public var audioLanguage: String?
    /// Audio formats: how many channels they have (2 for stereo, 6 for 5.1); nil when YouTube doesn't say.
    public var audioChannels: Int?
    /// Audio formats: YouTube's copy of a track with loud and quiet parts brought closer together.
    public var isVolumeLevelled: Bool
    /// A format whose URL YouTube sent scrambled (`url` is nil until it's solved, see
    /// `PlayerInfo.solvingSignatures`).
    public var signatureCipher: SignatureCipher?

    public init(
        id: UUID = UUID(), label: String, width: Int, height: Int, fps: Int, mimeType: String, url: URL? = nil,
        bitrate: Int? = nil, isOriginalAudio: Bool? = nil, audioLanguage: String? = nil, audioChannels: Int? = nil,
        isVolumeLevelled: Bool = false, signatureCipher: SignatureCipher? = nil
    ) {
        self.id = id
        self.label = label
        self.width = width
        self.height = height
        self.fps = fps
        self.mimeType = mimeType
        self.url = url
        self.bitrate = bitrate
        self.isOriginalAudio = isOriginalAudio
        self.audioLanguage = audioLanguage
        self.audioChannels = audioChannels
        self.isVolumeLevelled = isVolumeLevelled
        self.signatureCipher = signatureCipher
    }

    /// Quality tier from YouTube's own label (`"2160p60"` → 2160), falling back to the pixel
    /// height. Videos that are not 16:9 differ: 3840×1920 is height 1920 but YouTube's 2160p.
    public var nominalHeight: Int {
        Int(label.prefix(while: \.isNumber)).flatMap { $0 > 0 ? $0 : nil } ?? height
    }

    /// Whether it has more pixels than any Apple TV shows. Decoding them costs power and bandwidth, and
    /// not every Apple TV can.
    public var exceeds4K: Bool { nominalHeight > 2160 }

    public var qualityLabel: String { "\(nominalHeight)p\(fps > 30 ? "\(fps)" : "")" }

    /// Whether this is audio AVFoundation plays from an MP4 file: AAC, Dolby Digital or Dolby
    /// Digital Plus. YouTube's TV answers also list IAMF (`iamf.001.001.Opus`) as `audio/mp4`.
    public var isPlayableAudio: Bool {
        guard mimeType.hasPrefix("audio/mp4") else { return false }
        guard let codecs = DASHToHLS.codecs(fromMimeType: mimeType) else { return true }
        return ["mp4a.", "ac-3", "ec-3"].contains { codecs.hasPrefix($0) }
    }

    /// Short human-readable codec identifier derived from `mimeType`, e.g. "H.264", "VP9", "AV1".
    public var codecShortLabel: String {
        if mimeType.contains("avc1") { return "H.264" }
        // Adaptive WebM formats name SDR VP9 `codecs="vp9"`, HDR VP9 `vp09.02…`.
        if mimeType.contains("vp09") || mimeType.contains("\"vp9\"") { return "VP9" }
        if mimeType.contains("av01") { return "AV1" }
        if mimeType.contains("hvc1") || mimeType.contains("hev1") { return "HEVC" }
        if mimeType.contains("mp4") { return "mp4" }
        if mimeType.contains("webm") { return "webm" }
        return ""
    }
}

// MARK: - SponsorSegment

public struct SponsorSegment: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var start: TimeInterval
    public var end: TimeInterval
    public var category: Category
    /// The SponsorBlock API's own segment identifier (its `"UUID"` field) — an
    /// arbitrary string, not a Swift `UUID`, so it's kept separate from `id` (which
    /// is just a local SwiftUI-identity token, `Identifiable`-generated per fetch).
    /// `nil` for segments not sourced from a live API response (e.g. UI-test-injected
    /// synthetic segments). Required by `SponsorBlockService.reportIncorrect(uuid:)`
    /// (#67) — voting on a segment needs the API's own identifier, not ours.
    public var apiUUID: String?

    public enum Category: String, Codable, CaseIterable, Sendable {
        case sponsor = "sponsor"
        case selfPromo = "selfpromo"
        case interaction = "interaction"
        case intro = "intro"
        case outro = "outro"
        case preview = "preview"
        case hook = "hook"
        case filler = "filler"
        case musicOfftopic = "music_offtopic"
        case poiHighlight = "poi_highlight"
    }

    public init(id: UUID = UUID(), start: TimeInterval, end: TimeInterval, category: Category, apiUUID: String? = nil) {
        self.id = id
        self.start = start
        self.end = end
        self.category = category
        self.apiUUID = apiUUID
    }
}
