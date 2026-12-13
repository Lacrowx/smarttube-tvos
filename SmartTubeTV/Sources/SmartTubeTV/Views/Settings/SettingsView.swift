import AuthenticationServices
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
    @State private var showWebSignIn = false
    @State var showGithubQR = false
    @FocusState var focusedCategory: TVCategory?
    /// #126: whether the current visit to this screen has already passed the PIN
    /// check. Reset to `false` on `.onDisappear` (see body) so leaving and coming back
    /// to Settings (e.g. switching tabs) re-locks it — a parental-control PIN that
    /// only had to be entered once per app launch wouldn't stop a kid who's already
    /// seen the tab switch away and back.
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
        .onDisappear {
            if store.settings.settingsPINHash != nil { isUnlocked = false }
        }
    }

    private var settingsForm: some View {
        Form {
            accountSection
            playerSection
            generalSection
            uiSection
            sponsorBlockSection
            deArrowSection
            parentalControlsSection
            aboutSection
        }
        // Hide the blank navigation bar on iOS and tvOS — a visible nav bar on tvOS
        // conflicts with the TabView tab bar scroll-hide animation (issue #102 / gh-34).
        // .navigationBar placement is unavailable on macOS.
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showGithubQR) {
            GitHubQRView()
        }
        .sheet(item: $parentalControlsSheetMode) { mode in
            ParentalControlsSheet(mode: mode)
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
                                .overlay(Image(systemName: "person.fill").foregroundStyle(.secondary))
                        @unknown default:
                            Circle().fill(Color.secondary.opacity(0.3))
                        }
                    }
                    .frame(width: avatarSize, height: avatarSize)
                    .clipShape(Circle())
                    Text(auth.accountName ?? "Unknown")
                }
                NavigationLink {
                    ChannelSwitcherView()
                } label: {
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
            if auth.sapisid != nil {
                destructiveRow("Sign Out of YouTube Website") {
                    Task { await auth.clearWebSession() }
                }
                .accessibilityIdentifier("settings.webSignOutButton")
            } else {
                Button("Use YouTube Website Sign-In from iPhone") { showWebSignIn = true }
                    .accessibilityIdentifier("settings.webSignInButton")
                    .sheet(isPresented: $showWebSignIn) { WebSessionPairingView() }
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
            // A speed picked in the player is kept for the video's channel (tvOS player only).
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
            Toggle("Background Playback", isOn: $store.settings.backgroundPlaybackEnabled)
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
            Toggle("Sync to iCloud", isOn: $store.settings.iCloudSyncEnabled)
                .accessibilityIdentifier("settings.iCloudSyncToggle")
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

    private var uiSection: some View {
        Section("Interface") {
            appearanceRows
            feedRows
            homeRowsLink
        }
    }

    /// Theme, accent colour, thumbnails (and grid columns on iOS).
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

    /// What the feeds leave out.
    @ViewBuilder var feedRows: some View {
        @Bindable var store = store
        Toggle("Hide Shorts", isOn: $store.settings.hideShorts)
            .accessibilityIdentifier("settings.hideShortsToggle")
        Toggle("Hide Live Shorts", isOn: $store.settings.hideLiveShorts)
            .accessibilityIdentifier("settings.hideLiveShortsToggle")
        Toggle("Hide Video Premieres", isOn: $store.settings.hideVideoPremieres)
            .accessibilityIdentifier("settings.hideVideoPremieresToggle")
        Toggle("Per-Device Recommendations", isOn: $store.settings.perDeviceRecommendationsEnabled)
            .accessibilityIdentifier("settings.perDeviceRecommendationsToggle")
        Toggle("Hide Watched Videos", isOn: $store.settings.hideWatchedVideos)
            .accessibilityIdentifier("settings.hideWatchedVideosToggle")
        if store.settings.hideWatchedVideos {
            // tvOS has no Stepper.
            SettingsPicker(
                "Watched threshold", selection: $store.settings.hideWatchedThreshold,
                options: stride(from: 50, through: 100, by: 5).map { Double($0) / 100 }
            ) { threshold in
                Text("\(Int((threshold * 100).rounded()))%")
            }
            .accessibilityIdentifier("settings.hideWatchedThresholdStepper")
        }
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
                        case .showToast: Text("Show Toast")
                        case .nothing: Text("Nothing")
                        }
                    } label: {
                        Label {
                            Text(cat.displayName)
                        } icon: {
                            Circle()
                                .fill(cat.color)
                                .frame(width: 10, height: 10)
                        }
                    }
                    .accessibilityIdentifier("settings.sponsorBlock.\(cat.rawValue)")
                }

                // Minimum segment duration
                SettingsPicker(
                    "Min. Segment Length", selection: $store.settings.sponsorBlockMinSegmentDuration,
                    options: [0.0, 1.0, 2.0, 5.0, 10.0]
                ) { seconds in
                    if seconds == 0 { Text("Off") } else { Text("\(Int(seconds))s") }
                }

                // Excluded channels
                NavigationLink("Excluded Channels (\(store.settings.sponsorBlockExcludedChannels.count))") {
                    SponsorBlockExcludedChannelsView()
                }
                .accessibilityIdentifier("settings.sponsorBlockExcludedChannels")
            }
        } header: {
            Text("SponsorBlock")
        } footer: {
            Text("Skip \u{2014} auto-skips. Show Toast \u{2014} shows a skip button. Nothing \u{2014} plays through.")
        }
    }

    // MARK: - DeArrow

    var deArrowSection: some View {
        @Bindable var store = store
        return Section {
            Toggle("Enable DeArrow", isOn: $store.settings.deArrowEnabled)
        } header: {
            Text("DeArrow")
        } footer: {
            Text("Replace clickbait titles and thumbnails with community-sourced alternatives.")
        }
    }

    // MARK: - Experimental (macOS)

    // MARK: - About

    var aboutSection: some View {
        @Bindable var store = store
        return Section {
            LabeledContent("Version", value: appVersion)
            Button {
                showGithubQR = true
            } label: {
                Label("View on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
            }
            destructiveRow("Reset All Settings") { store.reset() }
                .accessibilityIdentifier("settings.resetAllButton")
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
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(v) (\(b))"
    }
}

// MARK: - SectionsSettingsView

/// Lets the user configure which sections appear in the sidebar / tab bar.
/// Mirrors Android's `MainUIData` section ordering/enabling UI.
struct SectionsSettingsView: View {
    @Environment(SettingsStore.self) private var store

    private let allSections = BrowseSection.allSections

    /// #156: visible sections in the user's own order (drag-to-reorder below), each
    /// resolved back to its `BrowseSection` for a title/icon.
    private var visibleSections: [BrowseSection] {
        store.settings.enabledSections.compactMap { type in allSections.first { $0.type == type } }
    }

    private var hiddenSections: [BrowseSection] {
        allSections.filter { !store.settings.enabledSections.contains($0.type) }
    }

    var body: some View {
        @Bindable var store = store
        List {
            Section {
                ForEach(visibleSections) { section in
                    HStack {
                        Text(section.title)
                        Spacer()
                        Button {
                            // Don't allow disabling the last section.
                            guard store.settings.enabledSections.count > 1 else { return }
                            store.settings.enabledSections.removeAll { $0 == section.type }
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .disabled(store.settings.enabledSections.count <= 1)
                    }
                }
                .onMove { offsets, destination in
                    store.settings.enabledSections.move(fromOffsets: offsets, toOffset: destination)
                }
            } header: {
                Text("Visible — drag to reorder")
            }

            if !hiddenSections.isEmpty {
                Section("Hidden") {
                    ForEach(hiddenSections) { section in
                        Button {
                            // Append to the end of the user's current order, rather than
                            // recomputing from canonical order, so re-enabling a section
                            // doesn't discard any reordering already done above.
                            store.settings.enabledSections.append(section.type)
                        } label: {
                            HStack {
                                Text(section.title).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "plus.circle.fill").foregroundStyle(.green)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle("Visible Sections")
    }
}

// MARK: - SponsorBlockExcludedChannelsView

/// Lists channels excluded from SponsorBlock processing.
/// Channels can be added from ChannelView and removed here via swipe-to-delete.
struct SponsorBlockExcludedChannelsView: View {
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        let sortedChannels = store.settings.sponsorBlockExcludedChannels
            .sorted { $0.value.localizedCompare($1.value) == .orderedAscending }
        return List {
            if sortedChannels.isEmpty {
                ContentUnavailableView(
                    "No Excluded Channels",
                    systemImage: "person.crop.circle.badge.minus",
                    description: Text(
                        "Open a channel and tap \u{201C}Exclude from SponsorBlock\u{201D} to add it here.")
                )
            } else {
                ForEach(sortedChannels, id: \.key) { channelId, title in
                    Text(title)
                }
                .onDelete { indices in
                    let ids = indices.map { sortedChannels[$0].key }
                    ids.forEach { store.settings.sponsorBlockExcludedChannels.removeValue(forKey: $0) }
                }
            }
        }
        .unclippedFocusedRows()
        .navigationTitle("Excluded Channels")
    }
}
