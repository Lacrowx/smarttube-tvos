import SmartTubeCore
import SwiftUI

// MARK: - Player

extension AppSettings.VideoEndAction {
    var title: LocalizedStringResource {
        switch self {
        case .stop: "Stop"
        case .playNext: "Play Next Video"
        case .shuffle: "Shuffle"
        case .loop: "Repeat"
        }
    }
}

extension SettingsView {
    @ViewBuilder var playerSections: some View {
        pictureAndSoundSection
        speedSection
        endOfVideoSection
        remoteAndLiveSection
    }

    private var pictureAndSoundSection: some View {
        @Bindable var store = store
        return Section("Picture & Sound") {
            SettingsPicker(
                "Default Quality", selection: $store.settings.preferredQuality,
                options: AppSettings.VideoQuality.allCases
            ) { quality in
                Text(LocalizedStringKey(quality.rawValue.capitalized))
            }
            .accessibilityIdentifier("settings.preferredQualityPicker")
            SettingsPicker(
                "Video Codec", selection: $store.settings.tvVideoCodec, options: AppSettings.TVVideoCodec.allCases
            ) { codec in
                Text(
                    codec.pickerLabel(
                        vp9Supported: HLSPlaybackPolicy.vp9DecoderAvailable,
                        av1Supported: HLSPlaybackPolicy.av1DecoderAvailable))
            }
            SettingsPicker(
                "Display Mode", selection: $store.settings.tvDisplayMode, options: AppSettings.TVDisplayMode.allCases
            ) { mode in
                Text(mode.pickerLabel)
            }
            // Where the Apple TV's output has more than two channels.
            Toggle("Surround Sound", isOn: $store.settings.surroundSound)
            SettingsPicker(
                "Preferred Audio Language", selection: $store.settings.preferredAudioLanguage,
                options: Self.audioLanguageCodes
            ) { code in
                Text(verbatim: Self.audioLanguageName(code))  // verbatim: localized already
            }
            .accessibilityIdentifier("settings.preferredAudioLanguageRow")
        }
    }

    private var speedSection: some View {
        @Bindable var store = store
        return Section("Speed") {
            SettingsPicker(
                "Playback Speed", selection: $store.settings.playbackSpeed, options: AppSettings.availableSpeeds
            ) { speed in
                speed == 1 ? Text("Normal") : Text(verbatim: playbackSpeedLabel(speed))  // verbatim: a number
            }
            .accessibilityIdentifier(AccessibilityID.settingsPlaybackSpeed)
            // A speed picked in the player is kept for the video's channel.
            Toggle("Remember Speed per Channel", isOn: $store.settings.rememberSpeedPerChannel)
                .accessibilityIdentifier(AccessibilityID.settingsRememberSpeedPerChannel)
            channelSettingsLink(from: .player)
        }
    }

    private var endOfVideoSection: some View {
        @Bindable var store = store
        return Section("End of Video") {
            SettingsPicker(
                "When a Video Ends", selection: $store.settings.whenVideoEnds,
                options: AppSettings.VideoEndAction.allCases
            ) { action in
                Text(action.title)
            }
            .accessibilityIdentifier(AccessibilityID.settingsWhenVideoEnds)
            // The creator's end screen, in a bubble in a corner.
            Toggle("End Cards", isOn: $store.settings.endCardsEnabled)
                .accessibilityIdentifier(AccessibilityID.settingsEndCards)
        }
    }

    private var remoteAndLiveSection: some View {
        @Bindable var store = store
        return Section("Remote & Live") {
            Toggle("Up Button Skips to Next Chapter", isOn: $store.settings.upSkipsToNextChapter)
            Toggle("Keep Up with Live", isOn: $store.settings.keepUpWithLive)
        }
    }

    /// Preferred Audio Language choices: `nil` is the video's own track.
    static let audioLanguageCodes: [String?] = [nil, "en", "es", "fr", "de", "ja", "ko", "pt-BR", "zh-Hans"]

    static func audioLanguageName(_ code: String?) -> String {
        switch code {
        case nil: return String(localized: "Original")
        case "en"?: return String(localized: "English")
        case "es"?: return String(localized: "Spanish")
        case "fr"?: return String(localized: "French")
        case "de"?: return String(localized: "German")
        case "ja"?: return String(localized: "Japanese")
        case "ko"?: return String(localized: "Korean")
        case "pt-BR"?: return String(localized: "Portuguese (Brazil)")
        case "zh-Hans"?: return String(localized: "Chinese (Simplified)")
        case let other?: return other
        }
    }
}
