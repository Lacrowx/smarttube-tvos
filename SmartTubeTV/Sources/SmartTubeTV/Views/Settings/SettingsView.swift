import SmartTubeCore
import SwiftUI

// MARK: - SettingsView
//
// App preferences.  Mirrors the Android settings presenters
// (PlayerData, MainUIData, SponsorBlockData, DeArrowData, AccountsData).

public struct SettingsView: View {
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) var store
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
    /// What the tab's stack has pushed.
    @Binding private var path: [SettingsRoute]

    init(path: Binding<[SettingsRoute]>) { _path = path }

    public var body: some View {
        Group {
            if let pinHash = store.settings.settingsPINHash, !isUnlocked {
                SettingsPINLockView(expectedHash: pinHash) { isUnlocked = true }
            } else {
                tvSettingsRoot
            }
        }
        .navigationDestination(for: SettingsRoute.self) { route in
            // Not on the stack: in the sidebar's tabs, pages it pushes don't get its environment.
            page(for: route)
                .environment(\.openSettingsChoice, OpenSettingsChoiceAction { path.append(.choice($0)) })
                .toggleStyle(PlatterLabelToggleStyle())
        }
        // A PIN set during this visit doesn't lock the screen it was set on.
        .onChange(of: store.settings.settingsPINHash) { old, new in
            if old == nil, new != nil { isUnlocked = true }
        }
        // Outside the `if`, so switching between the lock and the settings doesn't close them.
        .sheet(isPresented: $showSignIn) { SignInView() }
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
        case .homeLayout: TVHomeLayoutSettingsView().environment(\.settingsCategory, .homeAndFeeds)
        case .addHomeRow(let kind):
            TVAddOwnRowView<HomeRowSource>(kind: kind).environment(\.settingsCategory, .homeAndFeeds)
        case .editHomeRow(let source):
            let name = store.settings.tvHomeLayout.rows.first { $0.id == source.id }?.name
            TVEditHomeRowView(source: source, name: name).environment(\.settingsCategory, .homeAndFeeds)
        case .sidebar: TVSidebarSettingsView().environment(\.settingsCategory, .interface)
        case .addSidebarEntry(let kind):
            TVAddOwnRowView<SidebarEntry>(kind: kind).environment(\.settingsCategory, .interface)
        case .choice(let page): page.view.environment(\.settingsCategory, page.category)
        case .channelSwitcher: ChannelSwitcherView()
        case .blockedChannels:
            ChannelListSettingsView(
                title: "Blocked Channels", emptyTitle: "No Blocked Channels",
                emptyDescription:
                    "Choose \u{201C}Don't Recommend Channel\u{201D} on a video to hide its channel from Home, Subscriptions and Search.",
                emptySymbol: AppSymbol.blockChannel, footer: "Select a channel to show its videos again.",
                channels: $store.settings.blockedChannels
            )
            .environment(\.settingsCategory, .homeAndFeeds)
        case .excludedChannels:
            ChannelListSettingsView(
                title: "Excluded Channels", emptyTitle: "No Excluded Channels",
                emptyDescription: "Open a channel and select \u{201C}Skip Sponsors: On\u{201D} to add it here.",
                emptySymbol: AppSymbol.unsubscribe, footer: "Select a channel to skip sponsors on it again.",
                channels: $store.settings.sponsorBlockExcludedChannels
            )
            .environment(\.settingsCategory, .sponsorBlock)
        }
    }

    // MARK: - Parental Controls

    var parentalControlsSection: some View {
        Section {
            if store.settings.settingsPINHash == nil {
                settingsButton("Set PIN") { parentalControlsSheetMode = .set }
                    .accessibilityIdentifier("settings.setPINButton")
            } else {
                settingsButton("Change PIN") { parentalControlsSheetMode = .change }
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
                    AvatarImage(url: auth.accountAvatarURL, size: 64)
                    Text(auth.accountName ?? String(localized: "Unknown"))
                }
                NavigationLink(value: SettingsRoute.channelSwitcher) {
                    LabeledContent("Channel", value: auth.activeChannel?.name ?? "")
                }
                .accessibilityIdentifier("settings.channelLink")
                // Signing back in takes a code on another device, so ask first.
                destructiveRow("Sign Out") { confirmSignOut = true }
                    .accessibilityIdentifier("settings.signOutButton")
                    .confirmationDialog(
                        signOutQuestion, isPresented: $confirmSignOut,
                        titleVisibility: .visible
                    ) {
                        Button("Sign Out", role: .destructive) { auth.signOut() }
                        Button("Cancel", role: .cancel) {}
                    }
            } else {
                settingsButton("Sign in with Google") { showSignIn = true }
                    .accessibilityIdentifier("settings.signInButton")
            }
        }
    }

    private var signOutQuestion: LocalizedStringKey {
        guard let name = auth.accountName else { return "Sign out of your account?" }
        return "Sign out of \(name)?"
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

        func apply(to settings: inout AppSettings) {
            settings.compactThumbnails = self == .compact
            settings.highResThumbnails = self == .highResolution
        }
    }

    /// UI-only view over the two independent `compactThumbnails` / `highResThumbnails` flags.
    private var thumbnailStyle: Binding<ThumbnailStyle> {
        Binding(
            get: {
                if store.settings.compactThumbnails { return .compact }
                return store.settings.highResThumbnails ? .highResolution : .standard
            },
            set: { $0.apply(to: &store.settings) }
        )
    }

    @ViewBuilder var appearanceRows: some View {
        @Bindable var store = store
        SettingsPicker(
            "Theme", selection: $store.settings.themeName, options: AppSettings.ThemeName.allCases
        ) { theme in
            Text(theme.title)
        }
        .showingSample { theme in AppearanceSample { $0.themeName = theme } }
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
        .showingSample { choice in AppearanceSample { $0.accentColor = choice } }
        .accessibilityIdentifier("settings.accentColorPicker")
        SettingsPicker("Thumbnails", selection: thumbnailStyle, options: ThumbnailStyle.allCases) { style in
            Text(style.title)
        }
        .showingSample { style in AppearanceSample { style.apply(to: &$0) } }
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
        Toggle("Hide AI Channels", isOn: $store.settings.hideAIChannels)
            .accessibilityIdentifier(AccessibilityID.settingsHideAIChannels)
        if store.settings.hideAIChannels { AIChannelListRow() }
        NavigationLink(
            "Blocked Channels (\(store.settings.blockedChannels.count))", value: SettingsRoute.blockedChannels
        )
        .accessibilityIdentifier(AccessibilityID.settingsBlockedChannels)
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
                    .platterLabelColor()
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
                    Text(
                        "This also removes the Settings PIN, your lists of excluded and blocked channels, your Home layout and your sidebar with its pinned entries."
                    )
                }
        } header: {
            Text("About")
        }
    }

    // MARK: - Helpers

    /// An action row, its label in the label colour like a toggle's, not in the accent colour.
    private func settingsButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).platterLabelColor() }
    }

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
