import Foundation
import SmartTubeCore

// MARK: - PhoneSetting

/// One setting on the phone page: a switch, or a choice between options.
@MainActor
struct PhoneSetting {
    struct Section {
        let title: String
        let settings: [PhoneSetting]
    }

    let id: String
    let title: String
    /// nil for a switch.
    let options: [String]?
    let value: (AppSettings) -> Int
    let set: (inout AppSettings, Int) -> Void

    private static func toggle(
        _ title: LocalizedStringResource, _ setting: WritableKeyPath<AppSettings, Bool>
    ) -> PhoneSetting {
        PhoneSetting(
            id: title.key, title: String(localized: title), options: nil,
            value: { $0[keyPath: setting] ? 1 : 0 }, set: { $0[keyPath: setting] = $1 == 1 })
    }

    private static func choice<Value: Equatable>(
        _ title: LocalizedStringResource, _ setting: WritableKeyPath<AppSettings, Value>, options: [Value],
        name: (Value) -> String
    ) -> PhoneSetting {
        PhoneSetting(
            id: title.key, title: String(localized: title), options: options.map(name),
            value: { options.firstIndex(of: $0[keyPath: setting]) ?? 0 },
            set: { $0[keyPath: setting] = options[$1] })
    }
}

// MARK: - The app's settings

extension PhoneSetting {
    static func all(for settings: AppSettings) -> [Section] {
        sections(for: settings) + [interface, homeLook(for: settings), topShelf(for: settings), sidebarLook]
    }

    /// Those of the page's Settings tab; the others are on its Interface tab.
    static func sections(for settings: AppSettings) -> [Section] {
        [
            Section(title: String(localized: "Picture & Sound"), settings: pictureAndSound),
            Section(title: String(localized: "Speed"), settings: speed),
            Section(title: String(localized: "End of Video"), settings: endOfVideo),
            Section(title: String(localized: "Remote & Live"), settings: remoteAndLive),
            Section(title: String(localized: "Feeds"), settings: feeds),
            Section(title: String(localized: "SponsorBlock & DeArrow"), settings: sponsorBlock(for: settings)),
        ]
    }

    static var interface: Section {
        Section(
            title: String(localized: "Interface"),
            settings: [
                choice("Theme", \.themeName, options: AppSettings.ThemeName.allCases) { String(localized: $0.title) },
                choice(
                    "Accent Color", \.accentColor, options: AppSettings.AccentColorChoice.allCases,
                    name: \.displayName),
                choice("Card Size", \.cardSize, options: CardSize.allCases) { String(localized: $0.title) },
                toggle("High-Resolution Thumbnails", \.highResThumbnails),
            ])
    }

    /// As the TV shows them: Videos per Line counts the cards a line holds at the chosen size.
    static func homeLook(for settings: AppSettings) -> Section {
        Section(
            title: String(localized: "Home Layout"),
            settings: [
                toggle("Featured Videos", \.tvShowFeatured),
                choice("See All Card", \.tvHomeSeeAll, options: HomeSeeAllPosition.allCases) {
                    String(localized: $0.title)
                },
                choice("Videos per Line", \.tvHomeGridColumns, options: AppSettings.homeGridColumnOptions) {
                    settings.cardSize.columns($0).formatted()
                },
                choice("Recommended for You", \.tvRecommendedAge, options: RecommendedAge.allCases, name: \.title),
            ])
    }

    static func topShelf(for settings: AppSettings) -> Section {
        let home = settings.tvHomeLayout
        let choices = TopShelfLayout.choices(in: home)
        let rows = choices.map { source in
            PhoneSetting(
                id: "topShelf.\(source.id)", title: home.plainTitle(of: source), options: nil,
                value: { $0.tvTopShelf.rows.contains(source.id) ? 1 : 0 },
                set: { $0.tvTopShelf.setShown($1 == 1, source.id) })
        }
        let spots = TopShelfLayout.spotTitles.enumerated().map { index, title in
            PhoneSetting(
                id: title.key, title: String(localized: title), options: choices.map(home.plainTitle),
                value: { choices.firstIndex(of: $0.tvTopShelf.spots(in: home)[index]) ?? 0 },
                set: { $0.tvTopShelf.setSpot(index, to: choices[$1]) })
        }
        return Section(
            title: String(localized: "Top Shelf"),
            settings: [toggle("One Mixed Row", \.tvTopShelf.isMixed)] + (settings.tvTopShelf.isMixed ? spots : rows))
    }

    static var sidebarLook: Section {
        Section(
            title: String(localized: "Sidebar"), settings: [toggle("Group Pinned Entries", \.tvSidebarGroupsPinned)])
    }

    private static var pictureAndSound: [PhoneSetting] {
        [
            choice("Default Quality", \.preferredQuality, options: AppSettings.VideoQuality.allCases) {
                $0 == .auto ? String(localized: "Auto") : $0.rawValue
            },
            choice("Video Codec", \.tvVideoCodec, options: AppSettings.TVVideoCodec.allCases) {
                $0.pickerLabel(
                    vp9Supported: HLSPlaybackPolicy.vp9DecoderAvailable,
                    av1Supported: HLSPlaybackPolicy.av1DecoderAvailable)
            },
            choice("Display Mode", \.tvDisplayMode, options: AppSettings.TVDisplayMode.allCases, name: \.pickerLabel),
            toggle("Surround Sound", \.surroundSound),
            choice(
                "Preferred Audio Language", \.preferredAudioLanguage, options: SettingsView.audioLanguageCodes,
                name: SettingsView.audioLanguageName),
        ]
    }

    private static var speed: [PhoneSetting] {
        [
            choice("Playback Speed", \.playbackSpeed, options: AppSettings.availableSpeeds) {
                $0 == 1 ? String(localized: "Normal") : playbackSpeedLabel($0)
            },
            toggle("Remember Speed per Channel", \.rememberSpeedPerChannel),
        ]
    }

    private static var endOfVideo: [PhoneSetting] {
        [
            choice("When a Video Ends", \.whenVideoEnds, options: AppSettings.VideoEndAction.allCases) {
                String(localized: $0.title)
            },
            toggle("End Cards", \.endCardsEnabled),
        ]
    }

    private static var remoteAndLive: [PhoneSetting] {
        [
            toggle("Up Button Skips to Next Chapter", \.upSkipsToNextChapter),
            toggle("Keep Up with Live", \.keepUpWithLive),
        ]
    }

    private static var feeds: [PhoneSetting] {
        [
            toggle("Hide Shorts", \.hideShorts),
            toggle("Hide Live Shorts", \.hideLiveShorts),
            toggle("Hide Video Premieres", \.hideVideoPremieres),
            toggle("Hide AI Channels", \.hideAIChannels),
            toggle("More 4K Badges", \.moreResolutionBadges),
            choice(
                "Live Streams From", \.tvLiveRegion, options: LiveRegion.options, name: LiveRegion.optionName),
            choice("Watch History", \.historyState, options: AppSettings.HistoryState.allCases) {
                $0 == .enabled ? String(localized: "Enabled") : String(localized: "Disabled")
            },
            toggle("Record YouTube Answers", \.recordsYouTubeAnswers),
        ]
    }

    private static func sponsorBlock(for settings: AppSettings) -> [PhoneSetting] {
        var rows = [toggle("Enable SponsorBlock", \.sponsorBlockEnabled)]
        if settings.sponsorBlockEnabled {
            rows += SponsorSegment.Category.allCases.map(action)
            rows.append(
                choice(
                    "Min. Segment Length", \.sponsorBlockMinSegmentDuration, options: SettingsView.minSegmentLengths
                ) { $0 == 0 ? String(localized: "Off") : String(localized: "\(Int($0))s") })
        }
        rows.append(toggle("Enable DeArrow", \.deArrowEnabled))
        if settings.deArrowEnabled { rows.append(toggle("DeArrow Thumbnails", \.deArrowThumbnailsEnabled)) }
        return rows
    }

    private static func action(for category: SponsorSegment.Category) -> PhoneSetting {
        let actions = AppSettings.SponsorBlockAction.allCases
        return PhoneSetting(
            id: "sponsorBlock.\(category.rawValue)", title: category.displayName,
            options: actions.map { String(localized: $0.title) },
            value: { actions.firstIndex(of: $0.sponsorAction(for: category)) ?? 0 },
            set: { $0.sponsorBlockActions[category] = actions[$1] })
    }
}
