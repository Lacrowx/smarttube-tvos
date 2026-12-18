import Foundation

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
    public var autoplayEnabled: Bool
    /// Seconds before the player controls auto-hide after the last interaction.
    /// Mirrors Android's `PlayerData.controlsHideTimeoutMs`. Default: 4.
    public var controlsHideTimeout: Int

    /// When `true`, the current video replays from the start instead of advancing.
    public var loopEnabled: Bool
    /// When `true`, a live stream that falls behind the live edge jumps back to it
    /// (see `LiveEdgePolicy`). Off by default.
    public var keepUpWithLive: Bool
    /// When `true`, pressing Up on the remote while the player's controls are hidden jumps to
    /// the next chapter (tvOS player). Off by default, as in SmartTube for Android.
    public var upSkipsToNextChapter: Bool
    /// When `true` (default), a video's end cards (the creator's end screen) are offered in a
    /// bubble in a corner. Off skips loading them.
    public var endCardsEnabled: Bool
    /// When `true`, autoplay picks a random video from the related-videos list.
    public var shuffleEnabled: Bool
    /// When `true`, playing from the Current Queue picks a random remaining video instead of the next sequential one.
    /// Independent from `shuffleEnabled` (which shuffles YouTube recommendations after non-queue playback).
    public var queueShuffleEnabled: Bool

    // MARK: UI
    public var compactThumbnails: Bool
    /// Loads 1280×720 CDN thumbnails instead of the smaller API-provided ones.
    public var highResThumbnails: Bool
    /// #126: SHA256 hex digest of the Settings-screen parental-control PIN (see
    /// `SettingsPINHasher`). `nil` means no PIN is configured and Settings behaves as
    /// today with no lock. Never stores the raw PIN.
    public var settingsPINHash: String?
    public var hideShorts: Bool
    public var hideLiveShorts: Bool
    public var hideVideoPremieres: Bool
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
    /// BCP 47 language code of the user's preferred audio track (e.g. "es", "fr", "pt-BR").
    /// Only a fallback for videos with no track marked original: playback always starts in the
    /// original language. Set in Settings; picking a track in the player does not change it.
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
        /// YouTube's HLS stream limited to H.264 (up to 1080p).
        case h264
        /// YouTube's HLS stream with SDR VP9 variants (up to 2160p).
        case vp9
        /// AV1 adaptive files played through an app-built HLS playlist (up to 2160p).
        case av1

        /// Codecs to try before the regular H.264 path, best first, limited to what the device
        /// decodes. Empty means the regular path plays (H.264 up to 1080p).
        public func playbackOrder(vp9Supported: Bool, av1Supported: Bool = false) -> [TVVideoCodec] {
            let vp9: [TVVideoCodec] = vp9Supported ? [.vp9] : []
            switch self {
            case .h264: return []
            case .vp9: return vp9
            case .av1: return (av1Supported ? [.av1] : []) + vp9
            }
        }

        /// Settings picker label; names what plays instead when the device can't decode it.
        public func pickerLabel(vp9Supported: Bool, av1Supported: Bool = false) -> String {
            let plays = playbackOrder(vp9Supported: vp9Supported, av1Supported: av1Supported).first ?? .h264
            switch (self, plays) {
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

    /// tvOS: Home starts with the featured videos. Not a `HomeRowKind`: `tvHomeRows` saved before
    /// this setting existed would lack it and turn them off.
    public var tvShowFeatured: Bool

    /// tvOS: the rows shown on Home (Settings › Home & Feeds › Home Rows). All by default.
    /// `hideShorts` alone decides about the Shorts row.
    public var tvHomeRows: Set<HomeRowKind>

    /// tvOS: how old the videos in Home's Recommended for You may be.
    public var tvRecommendedAge: RecommendedAge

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
        autoplayEnabled = true
        controlsHideTimeout = 4
        loopEnabled = false
        keepUpWithLive = false
        upSkipsToNextChapter = false
        endCardsEnabled = true
        shuffleEnabled = false
        queueShuffleEnabled = false
        compactThumbnails = false
        highResThumbnails = false
        settingsPINHash = nil
        hideShorts = false
        hideLiveShorts = false
        hideVideoPremieres = false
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
        recordsYouTubeAnswers = false
        audioOnlyMode = false
        tvVideoCodec = .vp9
        tvDisplayMode = .matchVideo
        tvShowFeatured = true
        tvHomeRows = Set(HomeRowKind.allCases)
        tvRecommendedAge = .anyTime
    }
}

// MARK: - Forward-compatible Codable

// The synthesized init(from:) requires ALL non-Optional properties to be present in the
// stored JSON. If any property is added, renamed, or type-changed in a new app version,
// the decode throws and SettingsStore silently resets all settings to defaults (bug #181).
//
// This custom init(from:) uses decodeIfPresent with per-field defaults so that:
//  - New fields get their default value when absent from old JSON (forward compatibility).
//  - Renamed/type-changed fields fall back to defaults rather than wiping everything.

private extension KeyedDecodingContainer {
    /// Decodes T if the key exists and the value is the right type; returns `defaultValue`
    /// for absent keys, null values, or type mismatches — never throws.
    func safeDecode<T: Decodable>(_ type: T.Type, forKey key: Key, default defaultValue: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? defaultValue
    }
}

extension AppSettings {
    // Explicit CodingKeys keep JSON key names stable even if Swift property names change.
    enum CodingKeys: String, CodingKey {
        case preferredQuality
        case playbackSpeed
        case rememberSpeedPerChannel
        case channelPlaybackSpeeds
        case autoplayEnabled
        case controlsHideTimeout
        case loopEnabled
        case keepUpWithLive
        case upSkipsToNextChapter
        case endCardsEnabled
        case shuffleEnabled
        case queueShuffleEnabled
        case compactThumbnails
        case highResThumbnails
        case settingsPINHash
        case hideShorts
        case hideLiveShorts
        case hideVideoPremieres
        case themeName
        case accentColor
        case historyState
        case sponsorBlockEnabled
        case sponsorBlockActions
        case sponsorBlockMinSegmentDuration
        case sponsorBlockExcludedChannels
        case blockedChannels
        case preferredAudioLanguage
        case preferredCaptionLanguage
        case deArrowEnabled
        case deArrowThumbnailsEnabled
        case recordsYouTubeAnswers
        case audioOnlyMode
        case tvVideoCodec
        case tvDisplayMode
        case tvShowFeatured
        case tvHomeRows
        case tvRecommendedAge
    }

    /// Keys of removed settings that decoding still reads to migrate them.
    private enum LegacyCodingKeys: String, CodingKey {
        case preferH264
    }

    public init(from decoder: Decoder) throws {
        let defaults = AppSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preferredQuality = c.safeDecode(
            VideoQuality.self, forKey: .preferredQuality, default: defaults.preferredQuality)
        playbackSpeed = c.safeDecode(Double.self, forKey: .playbackSpeed, default: defaults.playbackSpeed)
        rememberSpeedPerChannel = c.safeDecode(
            Bool.self, forKey: .rememberSpeedPerChannel, default: defaults.rememberSpeedPerChannel)
        channelPlaybackSpeeds = c.safeDecode(
            [String: Double].self, forKey: .channelPlaybackSpeeds, default: defaults.channelPlaybackSpeeds)
        autoplayEnabled = c.safeDecode(Bool.self, forKey: .autoplayEnabled, default: defaults.autoplayEnabled)
        controlsHideTimeout = c.safeDecode(
            Int.self, forKey: .controlsHideTimeout, default: defaults.controlsHideTimeout)
        loopEnabled = c.safeDecode(Bool.self, forKey: .loopEnabled, default: defaults.loopEnabled)
        keepUpWithLive = c.safeDecode(Bool.self, forKey: .keepUpWithLive, default: defaults.keepUpWithLive)
        upSkipsToNextChapter = c.safeDecode(
            Bool.self, forKey: .upSkipsToNextChapter, default: defaults.upSkipsToNextChapter)
        endCardsEnabled = c.safeDecode(Bool.self, forKey: .endCardsEnabled, default: defaults.endCardsEnabled)
        shuffleEnabled = c.safeDecode(Bool.self, forKey: .shuffleEnabled, default: defaults.shuffleEnabled)
        queueShuffleEnabled = c.safeDecode(
            Bool.self, forKey: .queueShuffleEnabled, default: defaults.queueShuffleEnabled)
        compactThumbnails = c.safeDecode(Bool.self, forKey: .compactThumbnails, default: defaults.compactThumbnails)
        highResThumbnails = c.safeDecode(Bool.self, forKey: .highResThumbnails, default: defaults.highResThumbnails)
        settingsPINHash = c.safeDecode(String?.self, forKey: .settingsPINHash, default: defaults.settingsPINHash)
        hideShorts = c.safeDecode(Bool.self, forKey: .hideShorts, default: defaults.hideShorts)
        hideLiveShorts = c.safeDecode(Bool.self, forKey: .hideLiveShorts, default: defaults.hideLiveShorts)
        hideVideoPremieres = c.safeDecode(Bool.self, forKey: .hideVideoPremieres, default: defaults.hideVideoPremieres)
        themeName = c.safeDecode(ThemeName.self, forKey: .themeName, default: defaults.themeName)
        accentColor = c.safeDecode(AccentColorChoice.self, forKey: .accentColor, default: defaults.accentColor)
        historyState = c.safeDecode(HistoryState.self, forKey: .historyState, default: defaults.historyState)
        sponsorBlockEnabled = c.safeDecode(
            Bool.self, forKey: .sponsorBlockEnabled, default: defaults.sponsorBlockEnabled)
        sponsorBlockActions = Self.sponsorBlockActions(in: c, default: defaults.sponsorBlockActions)
        sponsorBlockMinSegmentDuration = c.safeDecode(
            Double.self, forKey: .sponsorBlockMinSegmentDuration, default: defaults.sponsorBlockMinSegmentDuration)
        sponsorBlockExcludedChannels = c.safeDecode(
            [String: String].self, forKey: .sponsorBlockExcludedChannels,
            default: defaults.sponsorBlockExcludedChannels)
        blockedChannels = c.safeDecode(
            [String: String].self, forKey: .blockedChannels, default: defaults.blockedChannels)
        preferredAudioLanguage = c.safeDecode(
            String?.self, forKey: .preferredAudioLanguage, default: defaults.preferredAudioLanguage)
        preferredCaptionLanguage = c.safeDecode(
            String?.self, forKey: .preferredCaptionLanguage, default: defaults.preferredCaptionLanguage)
        deArrowEnabled = c.safeDecode(Bool.self, forKey: .deArrowEnabled, default: defaults.deArrowEnabled)
        deArrowThumbnailsEnabled = c.safeDecode(
            Bool.self, forKey: .deArrowThumbnailsEnabled, default: defaults.deArrowThumbnailsEnabled)
        recordsYouTubeAnswers = c.safeDecode(
            Bool.self, forKey: .recordsYouTubeAnswers, default: defaults.recordsYouTubeAnswers)
        audioOnlyMode = c.safeDecode(Bool.self, forKey: .audioOnlyMode, default: defaults.audioOnlyMode)
        tvVideoCodec = c.safeDecode(
            TVVideoCodec.self, forKey: .tvVideoCodec,
            default: Self.prefersH264(in: decoder) ? .h264 : defaults.tvVideoCodec)
        tvDisplayMode = c.safeDecode(TVDisplayMode.self, forKey: .tvDisplayMode, default: defaults.tvDisplayMode)
        tvShowFeatured = c.safeDecode(Bool.self, forKey: .tvShowFeatured, default: defaults.tvShowFeatured)
        // By name: settings saved before a row was removed still list it.
        tvHomeRows = Set(
            c.safeDecode([String].self, forKey: .tvHomeRows, default: defaults.tvHomeRows.map(\.rawValue))
                .compactMap(HomeRowKind.init))
        tvRecommendedAge = c.safeDecode(
            RecommendedAge.self, forKey: .tvRecommendedAge, default: defaults.tvRecommendedAge)
    }

    /// Settings saved before the Video Codec picker existed: "Prefer H.264 Codec" on means H.264.
    private static func prefersH264(in decoder: any Decoder) -> Bool {
        (try? decoder.container(keyedBy: LegacyCodingKeys.self))?
            .safeDecode(Bool.self, forKey: .preferH264, default: false) ?? false
    }

    /// Saved as `[category, action, category, action, …]` and read pair by pair: a category or
    /// action this release doesn't know (saved by a newer beta) drops that pair, not every choice.
    private static func sponsorBlockActions(
        in c: KeyedDecodingContainer<CodingKeys>, default defaultValue: [SponsorSegment.Category: SponsorBlockAction]
    ) -> [SponsorSegment.Category: SponsorBlockAction] {
        guard let flat = (try? c.decodeIfPresent([String].self, forKey: .sponsorBlockActions)) ?? nil else {
            return defaultValue
        }
        var actions: [SponsorSegment.Category: SponsorBlockAction] = [:]
        for index in stride(from: 0, to: flat.count - 1, by: 2) {
            guard let category = SponsorSegment.Category(rawValue: flat[index]),
                let action = SponsorBlockAction(rawValue: flat[index + 1])
            else { continue }
            actions[category] = action
        }
        return actions
    }
}
