import SmartTubeCore
import SwiftUI

// MARK: - SponsorBlock and DeArrow

extension AppSettings.SponsorBlockAction {
    var title: LocalizedStringResource {
        switch self {
        case .skip: "Skip"
        case .showToast: "Show Skip Button"
        case .nothing: "Nothing"
        }
    }
}

extension SettingsView {
    static let minSegmentLengths = [0.0, 1.0, 2.0, 5.0, 10.0]

    var sponsorBlockSection: some View {
        @Bindable var store = store
        return Section {
            Toggle("Enable SponsorBlock", isOn: $store.settings.sponsorBlockEnabled)
                .accessibilityIdentifier("settings.sponsorBlockToggle")

            if store.settings.sponsorBlockEnabled {
                ForEach(SponsorSegment.Category.allCases, id: \.self) { cat in
                    SettingsPicker(
                        selection: Binding(
                            get: { store.settings.sponsorBlockActions[cat] ?? .nothing },
                            set: { store.settings.sponsorBlockActions[cat] = $0 }
                        ),
                        options: AppSettings.SponsorBlockAction.allCases
                    ) { action in
                        Text(action.title)
                    } label: {
                        Label {
                            Text(cat.displayName)
                        } icon: {
                            // SponsorBlock's own colours; the ring keeps the dark ones (Outro,
                            // Hook, Filler) visible on a dark background.
                            Circle()
                                .fill(cat.color)
                                .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 2))
                                .frame(width: 22, height: 22)
                        }
                    }
                    .accessibilityIdentifier("settings.sponsorBlock.\(cat.rawValue)")
                }

                SettingsPicker(
                    "Min. Segment Length", selection: $store.settings.sponsorBlockMinSegmentDuration,
                    options: Self.minSegmentLengths
                ) { seconds in
                    if seconds == 0 { Text("Off") } else { Text("\(Int(seconds))s") }
                }

                NavigationLink(
                    "Excluded Channels (\(store.settings.sponsorBlockExcludedChannels.count))",
                    value: SettingsRoute.excludedChannels
                )
                .accessibilityIdentifier("settings.sponsorBlockExcludedChannels")
            }
        } header: {
            Text("SponsorBlock")
        } footer: {
            Text(
                """
                Skip \u{2014} skips automatically. Show Skip Button \u{2014} press Select to skip. \
                Nothing \u{2014} plays through.
                """)
        }
    }

    // MARK: - DeArrow

    var deArrowSection: some View {
        @Bindable var store = store
        return Section {
            Toggle("Enable DeArrow", isOn: $store.settings.deArrowEnabled)
            Toggle("DeArrow Thumbnails", isOn: $store.settings.deArrowThumbnailsEnabled)
                .disabled(!store.settings.deArrowEnabled)
        } header: {
            Text("DeArrow")
        } footer: {
            Text(
                "Replace clickbait titles with community-sourced ones. Titles are looked up by part of a hash, so DeArrow doesn't learn which videos you see. Its thumbnails need the video ID itself."
            )
        }
    }
}
