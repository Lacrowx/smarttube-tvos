import SmartTubeCore
import SwiftUI

// MARK: - SettingsView
//
// App preferences.  Mirrors the Android settings presenters
// (PlayerData, MainUIData, SponsorBlockData, DeArrowData, AccountsData).

public struct SettingsView: View {
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @State private var showSignIn = false
    @State private var confirmSignOut = false
    @State private var confirmReset = false
    @State var showGithubQR = false
    @FocusState var focusedCategory: TVCategory?
    /// #126: whether the current visit to this screen has already passed the PIN
    /// check. Leaving the Settings tab gives its navigation stack a new identity
    /// (`MainTVTabView.settingsStackID`), which starts this view, and this flag, afresh:
    /// coming back re-locks Settings. Opening a category inside Settings does not.
    @State private var isUnlocked = false
    @State var parentalControlsSheetMode: ParentalControlsMode?

    public init() {}

    public var body: some View {
        Group {
            if let pinHash = store.settings.settingsPINHash, !isUnlocked {
                SettingsPINLockView(expectedHash: pinHash) { isUnlocked = true }
            } else {
                tvSettingsRoot
            }
        }
        .navigationDestination(for: SettingsRoute.self) { page(for: $0) }
        // A PIN set during this visit doesn't lock the screen it was set on.
        .onChange(of: store.settings.settingsPINHash) { old, new in
            if old == nil, new != nil { isUnlocked = true }
        }
        // Outside the `if`, so switching between the lock and the settings doesn't close them.
        .sheet(isPresented: $showGithubQR) {
            GitHubQRView()
        }
        .sheet(item: $parentalControlsSheetMode) { mode in
            ParentalControlsSheet(mode: mode)
        }
    }

    @ViewBuilder func page(for route: SettingsRoute) -> some View {
        @Bindable var store = store
        switch route {
        case .category(let category): tvCategoryPage(category)
        case .homeRows: TVHomeRowsSettingsView()
        case .channelSwitcher: ChannelSwitcherView()
        case .blockedChannels:
            ChannelListSettingsView(
                title: "Blocked Channels", emptyTitle: "No Blocked Channels",
                emptyDescription:
                    "Choose \u{201C}Don't Recommend Channel\u{201D} on a video to hide its channel from Home, Subscriptions and Search.",
                emptySymbol: AppSymbol.blockChannel, footer: "Select a channel to show its videos again.",
                channels: $store.settings.blockedChannels)
        case .excludedChannels:
            ChannelListSettingsView(
                title: "Excluded Channels", emptyTitle: "No Excluded Channels",
                emptyDescription: "Open a channel and select \u{201C}Skip Sponsors: On\u{201D} to add it here.",
                emptySymbol: AppSymbol.unsubscribe, footer: "Select a channel to skip sponsors on it again.",
                channels: $store.settings.sponsorBlockExcludedChannels)
        }
    }

    // MARK: - Parental Controls

    var parentalControlsSection: some View {
        Section {
            if store.settings.settingsPINHash == nil {
                Button("Set PIN") { parentalControlsSheetMode = .set }
                    .accessibilityIdentifier("settings.setPINButton")
            } else {
                Button("Change PIN") { parentalControlsSheetMode = .change }
                    .accessibilityIdentifier("settings.changePINButton")
                destructiveRow("Remove PIN") { parentalControlsSheetMode = .remove }
                    .accessibilityIdentifier("settings.removePINButton")
            }
        } header: {
            Text("Parental Controls")
        } footer: {
            Text("When a PIN is set, it must be entered every time this Settings screen is opened.")
        }
    }

    // MARK: - Account

    var accountSection: some View {
        Section("Account") {
            if auth.isSignedIn {
                HStack {
                    let avatarSize: CGFloat = 64
                    AsyncImage(url: auth.accountAvatarURL) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        case .failure, .empty:
                            Circle().fill(Color.secondary.opacity(0.3))
                                .overlay(Image(systemName: AppSymbol.personFill).foregroundStyle(.secondary))
                        @unknown default:
                            Circle().fill(Color.secondary.opacity(0.3))
                        }
                    }
                    .frame(width: avatarSize, height: avatarSize)
                    .clipShape(Circle())
                    Text(auth.accountName ?? "Unknown")
                }
                NavigationLink(value: SettingsRoute.channelSwitcher) {
                    LabeledContent("Channel", value: auth.activeChannel?.name ?? "")
                }
                .accessibilityIdentifier("settings.channelLink")
                // Signing back in takes a code on another device, so ask first.
                destructiveRow("Sign Out") { confirmSignOut = true }
                    .accessibilityIdentifier("settings.signOutButton")
                    .confirmationDialog(
                        "Sign out of \(auth.accountName ?? "your account")?", isPresented: $confirmSignOut,
                        titleVisibility: .visible
                    ) {
                        Button("Sign Out", role: .destructive) { auth.signOut() }
                        Button("Cancel", role: .cancel) {}
                    }
            } else {
                Button("Sign in with Google") { showSignIn = true }
                    .accessibilityIdentifier("settings.signInButton")
                    .sheet(isPresented: $showSignIn) { SignInView() }
            }
        }
    }

    // MARK: - Player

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
                Text(quality.rawValue.capitalized)
            }
            .accessibilityIdentifier("settings.preferredQualityPicker")

            SettingsPicker(
                "Preferred Audio Language", selection: $store.settings.preferredAudioLanguage,
                options: Self.audioLanguageCodes
            ) { code in
                Self.audioLanguageName(code)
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

    static func audioLanguageName(_ code: String?) -> Text {
        switch code {
        case nil: return Text("System Default")
        case "en"?: return Text("English")
        case "es"?: return Text("Spanish")
        case "fr"?: return Text("French")
        case "de"?: return Text("German")
        case "ja"?: return Text("Japanese")
        case "ko"?: return Text("Korean")
        case "pt-BR"?: return Text("Portuguese (Brazil)")
        case "zh-Hans"?: return Text("Chinese (Simplified)")
        case "original"?: return Text("Original Track Only")
        case let other?: return Text(verbatim: other)  // verbatim: a language code we have no name for
        }
    }

    // MARK: - General

    var generalSection: some View {
        @Bindable var store = store
        return Section {
            SettingsPicker(
                "Watch History", selection: $store.settings.historyState, options: AppSettings.HistoryState.allCases
            ) { state in
                switch state {
                case .enabled: Text("Enabled")
                case .disabled: Text("Disabled")
                }
            }
            if !LocalWatchHistoryStore.shared.entries.isEmpty {
                destructiveRow("Clear Watch History on This Device") {
                    LocalWatchHistoryStore.shared.clear()
                }
                .accessibilityIdentifier("settings.clearLocalHistoryButton")
            }
        } header: {
            Text("General")
        } footer: {
            Text(
                "Watch history is saved on this device. SmartTube also tries to report watches to your YouTube account, but YouTube may not always record them."
            )
        }
    }

    // MARK: - UI

    private enum ThumbnailStyle: Hashable, CaseIterable {
        case standard, highResolution, compact

        var title: LocalizedStringKey {
            switch self {
            case .standard: return "Standard"
            case .highResolution: return "High Resolution"
            case .compact: return "Compact"
            }
        }
    }

    /// UI-only view over the two independent `compactThumbnails` / `highResThumbnails` flags.
    private var thumbnailStyle: Binding<ThumbnailStyle> {
        Binding(
            get: {
                if store.settings.compactThumbnails { return .compact }
                return store.settings.highResThumbnails ? .highResolution : .standard
            },
            set: { style in
                store.settings.compactThumbnails = style == .compact
                store.settings.highResThumbnails = style == .highResolution
            }
        )
    }

    @ViewBuilder var appearanceRows: some View {
        @Bindable var store = store
        SettingsPicker(
            "Theme", selection: $store.settings.themeName, options: AppSettings.ThemeName.allCases
        ) { theme in
            Text(theme.rawValue)
        }
        .accessibilityIdentifier("settings.themeRow")
        SettingsPicker(
            "Accent Color", selection: $store.settings.accentColor, options: AppSettings.AccentColorChoice.allCases
        ) { choice in
            Label {
                Text(choice.displayName)
            } icon: {
                choice.swatch
            }
        }
        .accessibilityIdentifier("settings.accentColorPicker")
        SettingsPicker("Thumbnails", selection: thumbnailStyle, options: ThumbnailStyle.allCases) { style in
            Text(style.title)
        }
        .accessibilityIdentifier("settings.thumbnailStylePicker")
    }

    @ViewBuilder var feedRows: some View {
        @Bindable var store = store
        Toggle("Hide Shorts", isOn: $store.settings.hideShorts)
            .accessibilityIdentifier("settings.hideShortsToggle")
        Toggle("Hide Live Shorts", isOn: $store.settings.hideLiveShorts)
            .accessibilityIdentifier("settings.hideLiveShortsToggle")
        Toggle("Hide Video Premieres", isOn: $store.settings.hideVideoPremieres)
            .accessibilityIdentifier("settings.hideVideoPremieresToggle")
        NavigationLink(
            "Blocked Channels (\(store.settings.blockedChannels.count))", value: SettingsRoute.blockedChannels
        )
        .accessibilityIdentifier(AccessibilityID.settingsBlockedChannels)
    }

    // MARK: - SponsorBlock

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
                        switch action {
                        case .skip: Text("Skip")
                        case .showToast: Text("Show Skip Button")
                        case .nothing: Text("Nothing")
                        }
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
                    options: [0.0, 1.0, 2.0, 5.0, 10.0]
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

    // MARK: - About

    var aboutSection: some View {
        @Bindable var store = store
        return Section {
            LabeledContent("Version", value: appVersion)
            Button {
                showGithubQR = true
            } label: {
                Label("View on GitHub", systemImage: AppSymbol.sourceCode)
            }
            // It also removes the PIN, the excluded and blocked channels and the speeds per channel.
            destructiveRow("Reset All Settings") { confirmReset = true }
                .accessibilityIdentifier("settings.resetAllButton")
                .confirmationDialog(
                    "Reset all settings?", isPresented: $confirmReset, titleVisibility: .visible
                ) {
                    Button("Reset All Settings", role: .destructive) { store.reset() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This also removes the Settings PIN and your lists of excluded and blocked channels.")
                }
        } header: {
            Text("About")
        }
    }

    // MARK: - Helpers

    /// A destructive action row. On tvOS the red label would sit on the white focus platter
    /// (pink on white), so it is red only while unfocused.
    @ViewBuilder private func destructiveRow(
        _ title: LocalizedStringKey, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) { TVDestructiveRowLabel(title: title) }
    }

    private var appVersion: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(Bundle.main.releaseVersion) (\(build))"
    }
}
