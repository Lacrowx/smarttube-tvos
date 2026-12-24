import Foundation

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
        case channelPlaybackSpeedNames
        case controlsHideTimeout
        case whenVideoEnds
        case keepUpWithLive
        case upSkipsToNextChapter
        case endCardsEnabled
        case queueShuffleEnabled
        case cardSize
        case highResThumbnails
        case settingsPINHash
        case hideShorts
        case hideLiveShorts
        case hideVideoPremieres
        case hideAIChannels
        case moreResolutionBadges
        case themeName
        case accentColor
        case historyState
        case sponsorBlockEnabled
        case sponsorBlockActions
        case sponsorBlockMinSegmentDuration
        case sponsorBlockExcludedChannels
        case blockedChannels
        /// Under a new name: a language saved as `preferredAudioLanguage` hardly ever applied, and would now
        /// turn on dubs nobody expects.
        case preferredAudioLanguage = "audioLanguage"
        case preferredCaptionLanguage
        case deArrowEnabled
        case deArrowThumbnailsEnabled
        case phonePageEnabled
        case recordsYouTubeAnswers
        case audioOnlyMode
        case surroundSound
        case tvDisplayMode
        case tvShowFeatured
        case tvHomeLayout
        case tvHomeSeeAll
        case tvHomeGridColumns
        case tvTopShelf
        case tvRecommendedAge
        case tvLiveRegion
        case tvSidebarLayout
        case tvSidebarGroupsPinned
    }

    /// Keys of removed settings that decoding still reads to migrate them.
    private enum LegacyCodingKeys: String, CodingKey {
        case preferH264
        case tvVideoCodec
        case compactThumbnails
        case tvHomeCardSize
        case tvHomeRows
        case autoplayEnabled
        case loopEnabled
        case shuffleEnabled
    }

    public init(from decoder: Decoder) throws {
        let defaults = AppSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preferredQuality = Self.preferredQuality(in: c, of: decoder, default: defaults.preferredQuality)
        playbackSpeed = c.safeDecode(Double.self, forKey: .playbackSpeed, default: defaults.playbackSpeed)
        rememberSpeedPerChannel = c.safeDecode(
            Bool.self, forKey: .rememberSpeedPerChannel, default: defaults.rememberSpeedPerChannel)
        channelPlaybackSpeeds = c.safeDecode(
            [String: Double].self, forKey: .channelPlaybackSpeeds, default: defaults.channelPlaybackSpeeds)
        channelPlaybackSpeedNames = c.safeDecode(
            [String: String].self, forKey: .channelPlaybackSpeedNames, default: defaults.channelPlaybackSpeedNames)
        controlsHideTimeout = c.safeDecode(
            Int.self, forKey: .controlsHideTimeout, default: defaults.controlsHideTimeout)
        whenVideoEnds = Self.whenVideoEnds(in: c, of: decoder)
        keepUpWithLive = c.safeDecode(Bool.self, forKey: .keepUpWithLive, default: defaults.keepUpWithLive)
        upSkipsToNextChapter = c.safeDecode(
            Bool.self, forKey: .upSkipsToNextChapter, default: defaults.upSkipsToNextChapter)
        endCardsEnabled = c.safeDecode(Bool.self, forKey: .endCardsEnabled, default: defaults.endCardsEnabled)
        queueShuffleEnabled = c.safeDecode(
            Bool.self, forKey: .queueShuffleEnabled, default: defaults.queueShuffleEnabled)
        cardSize = Self.cardSize(in: c, of: decoder)
        highResThumbnails = c.safeDecode(Bool.self, forKey: .highResThumbnails, default: defaults.highResThumbnails)
        settingsPINHash = c.safeDecode(String?.self, forKey: .settingsPINHash, default: defaults.settingsPINHash)
        (hideShorts, hideLiveShorts) = Self.hiddenShorts(in: c, defaults: defaults)
        hideVideoPremieres = c.safeDecode(Bool.self, forKey: .hideVideoPremieres, default: defaults.hideVideoPremieres)
        hideAIChannels = c.safeDecode(Bool.self, forKey: .hideAIChannels, default: defaults.hideAIChannels)
        moreResolutionBadges = c.safeDecode(
            Bool.self, forKey: .moreResolutionBadges, default: defaults.moreResolutionBadges)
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
        (preferredAudioLanguage, preferredCaptionLanguage) = Self.preferredLanguages(in: c, defaults: defaults)
        (deArrowEnabled, deArrowThumbnailsEnabled) = Self.deArrow(in: c, defaults: defaults)
        phonePageEnabled = c.safeDecode(Bool.self, forKey: .phonePageEnabled, default: defaults.phonePageEnabled)
        recordsYouTubeAnswers = c.safeDecode(
            Bool.self, forKey: .recordsYouTubeAnswers, default: defaults.recordsYouTubeAnswers)
        audioOnlyMode = c.safeDecode(Bool.self, forKey: .audioOnlyMode, default: defaults.audioOnlyMode)
        surroundSound = c.safeDecode(Bool.self, forKey: .surroundSound, default: defaults.surroundSound)
        tvDisplayMode = c.safeDecode(TVDisplayMode.self, forKey: .tvDisplayMode, default: defaults.tvDisplayMode)
        tvShowFeatured = c.safeDecode(Bool.self, forKey: .tvShowFeatured, default: defaults.tvShowFeatured)
        (tvHomeLayout, tvTopShelf) = Self.homeAndTopShelf(in: c, of: decoder)
        tvHomeSeeAll = c.safeDecode(HomeSeeAllPosition.self, forKey: .tvHomeSeeAll, default: defaults.tvHomeSeeAll)
        tvHomeGridColumns = Self.homeGridColumns(in: c, default: defaults.tvHomeGridColumns)
        tvRecommendedAge = c.safeDecode(
            RecommendedAge.self, forKey: .tvRecommendedAge, default: defaults.tvRecommendedAge)
        tvLiveRegion = c.safeDecode(String?.self, forKey: .tvLiveRegion, default: defaults.tvLiveRegion)
        (tvSidebarLayout, tvSidebarGroupsPinned) = Self.sidebar(in: c, defaults: defaults)
    }

    private static func hiddenShorts(
        in c: KeyedDecodingContainer<CodingKeys>, defaults: AppSettings
    ) -> (all: Bool, live: Bool) {
        (
            c.safeDecode(Bool.self, forKey: .hideShorts, default: defaults.hideShorts),
            c.safeDecode(Bool.self, forKey: .hideLiveShorts, default: defaults.hideLiveShorts)
        )
    }

    private static func deArrow(
        in c: KeyedDecodingContainer<CodingKeys>, defaults: AppSettings
    ) -> (titles: Bool, thumbnails: Bool) {
        (
            c.safeDecode(Bool.self, forKey: .deArrowEnabled, default: defaults.deArrowEnabled),
            c.safeDecode(Bool.self, forKey: .deArrowThumbnailsEnabled, default: defaults.deArrowThumbnailsEnabled)
        )
    }

    private static func homeGridColumns(
        in container: KeyedDecodingContainer<CodingKeys>, default defaultValue: Int
    ) -> Int {
        let columns = container.safeDecode(Int.self, forKey: .tvHomeGridColumns, default: defaultValue)
        return homeGridColumnOptions.contains(columns) ? columns : defaultValue
    }

    private static func preferredLanguages(
        in c: KeyedDecodingContainer<CodingKeys>, defaults: AppSettings
    ) -> (audio: String?, captions: String?) {
        (
            c.safeDecode(String?.self, forKey: .preferredAudioLanguage, default: defaults.preferredAudioLanguage),
            c.safeDecode(String?.self, forKey: .preferredCaptionLanguage, default: defaults.preferredCaptionLanguage)
        )
    }

    /// Settings saved before this was one choice have a switch each for Loop, Autoplay and Shuffle.
    private static func whenVideoEnds(
        in container: KeyedDecodingContainer<CodingKeys>, of decoder: any Decoder
    ) -> VideoEndAction {
        if let action = try? container.decode(VideoEndAction.self, forKey: .whenVideoEnds) { return action }
        guard let legacy = try? decoder.container(keyedBy: LegacyCodingKeys.self) else { return .playNext }
        if legacy.safeDecode(Bool.self, forKey: .loopEnabled, default: false) { return .loop }
        guard legacy.safeDecode(Bool.self, forKey: .autoplayEnabled, default: true) else { return .stop }
        return legacy.safeDecode(Bool.self, forKey: .shuffleEnabled, default: false) ? .shuffle : .playNext
    }

    /// Settings saved before the whole app had one size have compact thumbnails, which are small cards, or
    /// a size of Home's cards alone.
    private static func cardSize(
        in container: KeyedDecodingContainer<CodingKeys>, of decoder: any Decoder
    ) -> CardSize {
        if let size = try? container.decode(CardSize.self, forKey: .cardSize) { return size }
        guard let legacy = try? decoder.container(keyedBy: LegacyCodingKeys.self) else { return .medium }
        if legacy.safeDecode(Bool.self, forKey: .compactThumbnails, default: false) { return .small }
        return legacy.safeDecode(CardSize.self, forKey: .tvHomeCardSize, default: .medium)
    }

    /// Settings saved before Home's rows could be moved have the names of the rows that were on.
    private static func homeLayout(
        in container: KeyedDecodingContainer<CodingKeys>, of decoder: any Decoder
    ) -> HomeLayout {
        if let layout = try? container.decode(HomeLayout.self, forKey: .tvHomeLayout) { return layout }
        guard let legacy = try? decoder.container(keyedBy: LegacyCodingKeys.self),
            let names = try? legacy.decode([String].self, forKey: .tvHomeRows)
        else { return HomeLayout() }
        return HomeLayout(builtInRows: Set(names.compactMap(HomeRowKind.init)))
    }

    /// A row turned off on Home before there was a Top Shelf doesn't turn up there.
    private static func homeAndTopShelf(
        in container: KeyedDecodingContainer<CodingKeys>, of decoder: any Decoder
    ) -> (home: HomeLayout, topShelf: TopShelfLayout) {
        let home = homeLayout(in: container, of: decoder)
        if let topShelf = try? container.decode(TopShelfLayout.self, forKey: .tvTopShelf) { return (home, topShelf) }
        var topShelf = TopShelfLayout()
        topShelf.rows.formIntersection(home.rows.filter(\.isOn).map(\.id))
        return (home, topShelf)
    }

    /// A layout saved before the pinned entries could be grouped may have them mixed in.
    private static func sidebar(
        in container: KeyedDecodingContainer<CodingKeys>, defaults: AppSettings
    ) -> (layout: SidebarLayout, groupsPinned: Bool) {
        let groupsPinned = container.safeDecode(
            Bool.self, forKey: .tvSidebarGroupsPinned, default: defaults.tvSidebarGroupsPinned)
        var layout = container.safeDecode(
            SidebarLayout.self, forKey: .tvSidebarLayout, default: defaults.tvSidebarLayout)
        if groupsPinned { layout.moveOwnRowsLast() }
        return (layout, groupsPinned)
    }

    /// Whoever had chosen H.264, in the Video Codec picker or with the "Prefer H.264 Codec" toggle before it, got 1080p
    /// at most, and keeps that.
    private static func preferredQuality(
        in container: KeyedDecodingContainer<CodingKeys>, of decoder: any Decoder, default defaultValue: VideoQuality
    ) -> VideoQuality {
        let quality = container.safeDecode(VideoQuality.self, forKey: .preferredQuality, default: defaultValue)
        guard quality.maxHeight ?? .max > 1080, let legacy = try? decoder.container(keyedBy: LegacyCodingKeys.self)
        else { return quality }
        let codec = legacy.safeDecode(String?.self, forKey: .tvVideoCodec, default: nil)
        let prefersH264 = legacy.safeDecode(Bool.self, forKey: .preferH264, default: false)
        return codec == "h264" || codec == nil && prefersH264 ? .q1080 : quality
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
