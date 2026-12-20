import SmartTubeCore
import SwiftUI

// MARK: - Player

extension SettingsView {
    var playerSection: some View {
        @Bindable var store = store
        return Section("Player") {
            SettingsPicker(
                "Playback Speed", selection: $store.settings.playbackSpeed, options: AppSettings.availableSpeeds
            ) { speed in
                Text(speed == 1.0 ? "Normal" : "\(speed, specifier: "%.2g")×")
            }
            // A speed picked in the player is kept for the video's channel.
            Toggle("Remember Speed per Channel", isOn: $store.settings.rememberSpeedPerChannel)
                .accessibilityIdentifier(AccessibilityID.settingsRememberSpeedPerChannel)

            SettingsPicker(
                "Default Quality", selection: $store.settings.preferredQuality,
                options: AppSettings.VideoQuality.allCases
            ) { quality in
                Text(LocalizedStringKey(quality.rawValue.capitalized))
            }
            .accessibilityIdentifier("settings.preferredQualityPicker")

            SettingsPicker(
                "Preferred Audio Language", selection: $store.settings.preferredAudioLanguage,
                options: Self.audioLanguageCodes
            ) { code in
                Text(verbatim: Self.audioLanguageName(code))  // verbatim: localized already
            }
            .accessibilityIdentifier("settings.preferredAudioLanguageRow")

            Toggle("Loop Video", isOn: $store.settings.loopEnabled)
            Toggle("Keep Up with Live", isOn: $store.settings.keepUpWithLive)
            Toggle("Up Button Skips to Next Chapter", isOn: $store.settings.upSkipsToNextChapter)
            Toggle("Shuffle", isOn: $store.settings.shuffleEnabled)

            Toggle("Autoplay next video", isOn: $store.settings.autoplayEnabled)
            // The creator's end screen, in a bubble in a corner.
            Toggle("End Cards", isOn: $store.settings.endCardsEnabled)
                .accessibilityIdentifier(AccessibilityID.settingsEndCards)
            SettingsPicker(
                "Video Codec", selection: $store.settings.tvVideoCodec, options: AppSettings.TVVideoCodec.allCases
            ) { codec in
                Text(
                    codec.pickerLabel(
                        vp9Supported: HLSPlaybackPolicy.vp9DecoderAvailable,
                        av1Supported: HLSPlaybackPolicy.av1DecoderAvailable))
            }
            // Where the Apple TV's output has more than two channels.
            Toggle("Surround Sound", isOn: $store.settings.surroundSound)
            SettingsPicker(
                "Display Mode", selection: $store.settings.tvDisplayMode, options: AppSettings.TVDisplayMode.allCases
            ) { mode in
                Text(mode.pickerLabel)
            }
        }
    }

    /// Preferred Audio Language choices: `nil` is the system default, "original" the video's
    /// own track.
    static let audioLanguageCodes: [String?] = [
        nil, "en", "es", "fr", "de", "ja", "ko", "pt-BR", "zh-Hans", "original",
    ]

    static func audioLanguageName(_ code: String?) -> String {
        switch code {
        case nil: return String(localized: "System Default")
        case "en"?: return String(localized: "English")
        case "es"?: return String(localized: "Spanish")
        case "fr"?: return String(localized: "French")
        case "de"?: return String(localized: "German")
        case "ja"?: return String(localized: "Japanese")
        case "ko"?: return String(localized: "Korean")
        case "pt-BR"?: return String(localized: "Portuguese (Brazil)")
        case "zh-Hans"?: return String(localized: "Chinese (Simplified)")
        case "original"?: return String(localized: "Original Track Only")
        case let other?: return other
        }
    }
}
