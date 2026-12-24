import Foundation

// MARK: - CardSize

/// How large the cards of videos, Shorts, channels and playlists are on every page.
public enum CardSize: String, Codable, CaseIterable, Sendable {
    case small, medium, large
}

// MARK: - AppSettings

/// Persisted app-wide preferences.
public struct AppSettings: Codable, Equatable {
    // MARK: Player
    public var preferredQuality: VideoQuality
    public var playbackSpeed: Double
    /// When `true` (default), a speed picked in the player is remembered for the video's channel
    /// (`channelPlaybackSpeeds`) instead of only lasting until the next video.
    public var rememberSpeedPerChannel: Bool
    /// Channel ID → speed picked in the player for that channel. Only speeds that differ from
    /// `playbackSpeed` are kept (see `ChannelPlaybackSpeed`).
    public var channelPlaybackSpeeds: [String: Double]
    /// Channel ID → name of the channels in `channelPlaybackSpeeds`, for their list in Settings.
    public var channelPlaybackSpeedNames: [String: String]
    /// Seconds before the player controls auto-hide after the last interaction.
    /// Mirrors Android's `PlayerData.controlsHideTimeoutMs`. Default: 4.
    public var controlsHideTimeout: Int

    public enum VideoEndAction: String, Codable, CaseIterable, Sendable {
        case stop, playNext, shuffle, loop

        /// Whether a recommendation plays: the first one, or with `shuffle` any of them.
        public var playsRecommendation: Bool { self == .playNext || self == .shuffle }
    }
    /// What follows a video. The queue and "Play Next" picks come first, except with `loop`.
    public var whenVideoEnds: VideoEndAction
    /// When `true`, a live stream that falls behind the live edge jumps back to it
    /// (see `LiveEdgePolicy`). Off by default.
    public var keepUpWithLive: Bool
    /// When `true`, pressing Up on the remote while the player's controls are hidden jumps to
    /// the next chapter (tvOS player). Off by default, as in SmartTube for Android.
    public var upSkipsToNextChapter: Bool
    /// When `true` (default), a video's end cards (the creator's end screen) are offered in a
    /// bubble in a corner. Off skips loading them.
    public var endCardsEnabled: Bool
    /// When `true`, playing from the Current Queue picks a random remaining video instead of the next sequential one.
    /// Independent from `whenVideoEnds` (whose `shuffle` picks from YouTube recommendations after non-queue playback).
    public var queueShuffleEnabled: Bool

    // MARK: UI
    public var cardSize: CardSize
    /// Loads 1280×720 CDN thumbnails instead of the smaller API-provided ones.
    public var highResThumbnails: Bool
    /// #126: SHA256 hex digest of the Settings-screen parental-control PIN (see
    /// `SettingsPINHasher`). `nil` means no PIN is configured and Settings behaves as
    /// today with no lock. Never stores the raw PIN.
    public var settingsPINHash: String?
    public var hideShorts: Bool
    public var hideLiveShorts: Bool
    public var hideVideoPremieres: Bool
    /// Leaves out the channels of `AIChannelStore`.
    public var hideAIChannels: Bool
    /// Shows `NextInfo.accountRelatedVideos` as related videos, in the player and on Home.
    public var moreResolutionBadges: Bool
    public var themeName: ThemeName
    public var accentColor: AccentColorChoice

    // MARK: General

    /// Controls whether watch history is recorded locally and fetched from YouTube.
    /// Mirrors Android's `GeneralData.historyEnabled`.
    public enum HistoryState: String, Codable, CaseIterable, Sendable {
        /// Default — history is fetched from YouTube and local positions are saved.
        case enabled = "enabled"
        /// History section shows nothing and local watch positions are not saved.
        case disabled = "disabled"
    }
    public var historyState: HistoryState

    // MARK: SponsorBlock

    /// Per-segment action that controls how each SponsorBlock category is handled.
    /// Mirrors Android's per-category action setting in `SponsorBlockData`.
    public enum SponsorBlockAction: String, Codable, CaseIterable, Sendable {
        /// Automatically skip the segment without user interaction.
        case skip = "skip"
        /// Show a dismissible toast and let the user manually skip.
        case showToast = "showToast"
        /// Take no action — segment plays through normally.
        case nothing = "nothing"
    }

    public var sponsorBlockEnabled: Bool
    /// Per-category action. Categories absent from this dict are treated as `.nothing`.
    public var sponsorBlockActions: [SponsorSegment.Category: SponsorBlockAction]
    /// Minimum segment length (seconds). Segments shorter than this value are ignored.
    /// 0 means "accept all" (no filtering). Mirrors Android's `SponsorBlockData.minSegmentDuration`.
    public var sponsorBlockMinSegmentDuration: Double
    /// Channels where SponsorBlock is disabled. Key = channelId, value = display title.
    /// Mirrors Android's `SponsorBlockData.excludedChannels`.
    public var sponsorBlockExcludedChannels: [String: String]
    /// Channels hidden from the feed via "Don't Recommend Channel". Key = channelId, value = channel title.
    /// Persists across sessions.
    public var blockedChannels: [String: String]

    /// The categories whose action is not `.nothing`; none while SponsorBlock is off.
    /// Passed to `SponsorBlockService.fetchSegments`, which asks nothing for an empty set, so
    /// neither a video nor a prefetch contacts SponsorBlock when it is off.
    public var activeSponsorCategories: Set<SponsorSegment.Category> {
        guard sponsorBlockEnabled else { return [] }
        return Set(sponsorBlockActions.compactMap { $0.value != .nothing ? $0.key : nil })
    }

    public func sponsorAction(for category: SponsorSegment.Category) -> SponsorBlockAction {
        sponsorBlockActions[category] ?? .nothing
    }

    // MARK: Audio
    /// BCP 47 language code of the audio track videos start with where they have it (e.g. "es",
    /// "pt-BR"); nil for the original language. Set in Settings; picking a track in the player does
    /// not change it.
    public var preferredAudioLanguage: String?

    /// BCP 47 language code of the user's last selected caption track (e.g. "en", "es").
    /// `nil` means captions are off. Set implicitly when the user picks a caption track in the player.
    /// Applied automatically to each new video on load.
    public var preferredCaptionLanguage: String?

    // MARK: DeArrow
    public var deArrowEnabled: Bool
    /// Community thumbnails too (off by default). DeArrow's thumbnail server needs the video ID,
    /// unlike the title lookup, which sends only part of a hash of it.
    public var deArrowThumbnailsEnabled: Bool

    // MARK: Phone page
    /// Serves a page on the local network, for settings, comments and live chat on a phone. Off by
    /// default: not everyone wants a server on their Apple TV.
    public var phonePageEnabled: Bool

    // MARK: Diagnostics
    /// Keeps every answer of YouTube in the `ResponseJournal`, not only the broken ones.
    public var recordsYouTubeAnswers: Bool

    // MARK: Audio-only mode
    /// When `true`, videos load only the audio stream and display the thumbnail.
    /// ~90% data reduction vs 1080p. Live streams are excluded automatically.
    public var audioOnlyMode: Bool

    /// tvOS video codec for playback above 1080p. YouTube's HLS streams carry H.264 only up
    /// to 1080p; higher tiers are VP9 (needs Apple's supplemental VP9 decoder, tvOS 26.2+)
    /// or, outside HLS, AV1. A choice the device cannot decode falls back: AV1 to VP9, VP9 to
    /// H.264.
    public enum TVVideoCodec: String, Codable, CaseIterable, Sendable {
        /// Whatever the device decodes, so that a video plays in the best picture there is of it.
        case auto
        /// YouTube's HLS stream limited to H.264 (up to 1080p).
        case h264
        /// YouTube's HLS stream with SDR VP9 variants (up to 2160p). `vp9` was the default before `auto` and is saved
        /// for everyone who never chose, so it is read as an unknown value: the default.
        case vp9 = "vp9Only"
        /// AV1 adaptive files played through an app-built HLS playlist (up to 2160p).
        case av1

        /// Codecs to try before the regular H.264 path, best first, limited to what the device
        /// decodes. Empty means the regular path plays (H.264 up to 1080p).
        public func playbackOrder(vp9Supported: Bool, av1Supported: Bool = false) -> [TVVideoCodec] {
            let vp9: [TVVideoCodec] = vp9Supported ? [.vp9] : []
            let av1: [TVVideoCodec] = av1Supported ? [.av1] : []
            switch self {
            case .auto: return vp9 + av1
            case .h264: return []
            case .vp9: return vp9
            case .av1: return av1 + vp9
            }
        }

        /// Settings picker label; names what plays instead when the device can't decode it.
        public func pickerLabel(vp9Supported: Bool, av1Supported: Bool = false) -> String {
            let plays = playbackOrder(vp9Supported: vp9Supported, av1Supported: av1Supported).first ?? .h264
            switch (self, plays) {
            case (.auto, _): return String(localized: "Auto")
            case (.h264, _): return String(localized: "H.264 (up to 1080p)")
            case (.vp9, .vp9): return String(localized: "VP9 (up to 4K)")
            case (.vp9, _): return String(localized: "VP9 (not supported, plays H.264)")
            case (.av1, .av1): return String(localized: "AV1 (up to 4K, experimental)")
            case (.av1, .vp9): return String(localized: "AV1 (not supported, plays VP9)")
            case (.av1, _): return String(localized: "AV1 (not supported, plays H.264)")
            }
        }
    }
    public var tvVideoCodec: TVVideoCodec

    /// tvOS: plays a video's surround sound (5.1) where the Apple TV's output has more than two
    /// channels: a receiver or soundbar, or headphones with Spatial Audio.
    public var surroundSound: Bool

    /// tvOS display mode: which dynamic range the app asks the TV for (takes effect with the
    /// Apple TV's Match Content settings on). YouTube serves HDR as HDR10/HLG, never Dolby
    /// Vision, so keeping the app in HDR10 avoids switching the TV out of and back into a
    /// Dolby Vision default around every HDR video.
    public enum TVDisplayMode: String, Codable, CaseIterable, Sendable {
        /// Each video's own mode; menus use the Apple TV's default.
        case matchVideo
        /// HDR10 for menus and HDR videos; SDR videos switch to SDR.
        case hdr10SDRVideosInSDR
        /// HDR10 throughout, SDR videos included.
        case hdr10Always

        /// What to ask tvOS for.
        public enum Request: Equatable, Sendable {
            /// No request: the Apple TV's default mode.
            case systemDefault
            /// The playing video's own preferred mode (range and frame rate).
            case videoOwn
            /// SDR, or HDR10, at the video's frame rate (the current one while browsing).
            case sdr, hdr10
        }

        /// - Parameter videoIsHDR: whether the playing video is HDR; `nil` while no video plays.
        public func request(videoIsHDR: Bool?) -> Request {
            switch (self, videoIsHDR) {
            case (.matchVideo, nil): return .systemDefault
            case (.matchVideo, _): return .videoOwn
            case (.hdr10SDRVideosInSDR, false?): return .sdr
            case (.hdr10SDRVideosInSDR, _), (.hdr10Always, _): return .hdr10
            }
        }

        public var pickerLabel: String {
            switch self {
            case .matchVideo: return String(localized: "Match each video")
            case .hdr10SDRVideosInSDR: return String(localized: "HDR10 (SDR videos in SDR)")
            case .hdr10Always: return String(localized: "Always HDR10")
            }
        }
    }
    public var tvDisplayMode: TVDisplayMode

    /// tvOS: Home starts with the featured videos. Not a row of `tvHomeLayout`: they are always on
    /// top.
    public var tvShowFeatured: Bool

    /// tvOS: Home's rows and their order (Settings › Interface › Home Layout).
    public var tvHomeLayout: HomeLayout
    public var tvHomeSeeAll: HomeSeeAllPosition
    /// Videos on a line of Home's Recommended for You grid (one of `homeGridColumnOptions`).
    public var tvHomeGridColumns: Int
    /// tvOS: what is above the Apple TV's Home Screen (Settings › Interface › Top Shelf).
    public var tvTopShelf: TopShelfLayout

    /// tvOS: how old the videos in Home's Recommended for You may be.
    public var tvRecommendedAge: RecommendedAge
    /// tvOS: the country the Live page shows streams of (`LiveRegion.codes`); nil for the Apple TV's.
    public var tvLiveRegion: String?

    /// tvOS: the sidebar's entries and their order (Settings › Interface › Sidebar).
    public var tvSidebarLayout: SidebarLayout
    /// tvOS: the pinned entries go under a heading of their own, below the app's pages.
    public var tvSidebarGroupsPinned: Bool {
        didSet { if tvSidebarGroupsPinned { tvSidebarLayout.moveOwnRowsLast() } }
    }

    /// Whether adaptive-format selection prefers H.264. On tvOS the Video Codec picker
    /// replaces the "Prefer H.264 Codec" toggle, so choosing H.264 there is the preference.
    public var prefersH264Formats: Bool {
        tvVideoCodec == .h264
    }

    // MARK: Types

    /// Canonical ordered list of selectable playback speeds — single source of truth.
    /// Includes the in-between steps 1.35, 1.45, 1.6 and 1.8 (as in SmartTube for Android).
    public static let availableSpeeds: [Double] = [
        0.25, 0.5, 0.75, 1.0, 1.25, 1.35, 1.45, 1.5, 1.6, 1.75, 1.8, 2.0,
    ]

    /// `.system` keeps the `AccentColor` asset from the app bundle.
    public enum AccentColorChoice: String, Codable, CaseIterable, Sendable {
        case system, red, orange, yellow, green, mint, teal, blue, indigo, purple, pink
    }

    public enum VideoQuality: String, Codable, CaseIterable, Sendable {
        case auto = "auto"
        case q2160 = "2160p"
        case q1440 = "1440p"
        case q1080 = "1080p"
        case q720 = "720p"
        case q480 = "480p"
        case q360 = "360p"
        case q240 = "240p"
        case q144 = "144p"

        /// `nil` for `.auto` (no cap).
        public var maxHeight: Int? {
            switch self {
            case .auto: return nil
            case .q144: return 144
            case .q240: return 240
            case .q360: return 360
            case .q480: return 480
            case .q720: return 720
            case .q1080: return 1080
            case .q1440: return 1440
            case .q2160: return 2160
            }
        }

        public static func from(height: Int) -> VideoQuality? {
            allCases.first { $0.maxHeight == height }
        }
    }

    public enum ThemeName: String, Codable, CaseIterable {
        case system = "System"
        case dark = "Dark"
        case light = "Light"
    }

    // MARK: Defaults

    public init() {
        preferredQuality = .auto
        playbackSpeed = 1.0
        rememberSpeedPerChannel = true
        channelPlaybackSpeeds = [:]
        channelPlaybackSpeedNames = [:]
        controlsHideTimeout = 4
        whenVideoEnds = .playNext
        keepUpWithLive = false
        upSkipsToNextChapter = false
        endCardsEnabled = true
        queueShuffleEnabled = false
        cardSize = .medium
        highResThumbnails = false
        settingsPINHash = nil
        hideShorts = false
        hideLiveShorts = false
        hideVideoPremieres = false
        hideAIChannels = false
        moreResolutionBadges = false
        themeName = .system
        accentColor = .system
        historyState = .enabled
        sponsorBlockEnabled = true
        // Defaults mirror Android's SponsorBlockData.
        sponsorBlockActions = [
            .sponsor: .skip,
            .selfPromo: .skip,
            .interaction: .showToast,
            .intro: .showToast,
            .outro: .nothing,
            .preview: .showToast,
            .hook: .nothing,
            .filler: .nothing,
            .musicOfftopic: .showToast,
            .poiHighlight: .nothing,
        ]
        sponsorBlockMinSegmentDuration = 0
        sponsorBlockExcludedChannels = [:]
        blockedChannels = [:]
        preferredAudioLanguage = nil
        preferredCaptionLanguage = nil
        deArrowEnabled = false
        deArrowThumbnailsEnabled = false
        phonePageEnabled = false
        recordsYouTubeAnswers = false
        audioOnlyMode = false
        tvVideoCodec = .auto
        surroundSound = true
        tvDisplayMode = .matchVideo
        tvShowFeatured = true
        tvHomeLayout = HomeLayout()
        tvHomeSeeAll = .end
        tvHomeGridColumns = 4
        tvTopShelf = TopShelfLayout()
        tvRecommendedAge = .anyTime
        tvLiveRegion = nil
        tvSidebarLayout = SidebarLayout()
        tvSidebarGroupsPinned = true
    }
}
