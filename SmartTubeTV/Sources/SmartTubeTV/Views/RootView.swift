import OSLog
import SmartTubeCore
import SwiftUI

// MARK: - RootView
//
// Entry point: the main tab UI. Signing in is optional and offered where it is needed.

public struct RootView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.scenePhase) private var scenePhase
    @State private var cardPresenter = TVCardPresenter()

    public init() {}

    public var body: some View {
        Group {
            MainTVTabView()
                .tvCardPresenter(cardPresenter, api: api)
                .tvAppUpdates()
                .background(TVLongPressScrollStopper())
        }
        .tint(store.settings.accentColor.color)
        .environment(\.accentChoice, store.settings.accentColor)
        .environment(\.cardDensity, CardDensity(store.settings))
        .preferredColorScheme(store.settings.themeName.colorScheme)
        // Settings → Display Mode: the TV mode the app asks for, in menus and while playing.
        .onChange(of: store.settings.tvDisplayMode, initial: true) { _, mode in
            PlayerDisplayMatcher.shared.setMode(mode)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { PlayerDisplayMatcher.shared.sceneBecameActive() }
        }
    }
}

// MARK: - AppSection

enum AppSection: Hashable {
    case home
    case search
    case library(LibraryView.LibrarySection)
    case settings

    var title: String {
        switch self {
        case .home: String(localized: "Home")
        case .search: String(localized: "Search")
        case .library(let section): section.title
        case .settings: String(localized: "Settings")
        }
    }

    var icon: String {
        switch self {
        case .home: AppSymbol.home
        case .search: AppSymbol.search
        case .library(let section): section.icon
        case .settings: AppSymbol.settings
        }
    }
}

// MARK: - MainTVTabView  (tvOS)
// The system sidebar: it opens from the left edge and closes to a label while focus is in the page.
// Each section contains a NavigationStack so drill-down is available within it.

struct MainTVTabView: View {
    @State private var selectedTab: AppSection = .home
    /// How often each section was picked in the sidebar: a page reloads or goes to its top then.
    @State private var picks: [AppSection: Int] = [:]
    /// Changes when the Settings tab is left, so coming back starts at its top level instead
    /// of inside the category page that was open.
    @State private var settingsStackID = UUID()
    /// What each tab's stack has pushed.
    @State private var paths: [AppSection: [AppRoute]] = [:]
    @State private var settingsPath: [SettingsRoute] = []
    /// The one player presenter, for every tab.
    @State private var player = VideoPlayerPresenter()
    @State private var focusReturn = TVSidebarFocusReturn()
    @Environment(SettingsStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: selection) {
            tab(.home)
            tab(.search)
            TabSection("Library") {
                ForEach(LibraryView.LibrarySection.allCases) { tab(.library($0)) }
            }
            // In a section of its own: the sidebar lists tabs outside any section first.
            TabSection {
                tab(.settings)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .sidebarAccountFooter()
        .onReceive(NotificationCenter.default.publisher(for: UIFocusSystem.didUpdateNotification)) {
            focusReturn.focusDidUpdate($0)
        }
        .onChange(of: selectedTab) { old, _ in
            if old == .settings { resetSettings() }
        }
        // Whoever opens the app next has to enter the PIN, also when Settings was left open.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, store.settings.settingsPINHash != nil { resetSettings() }
        }
        // With focus in the sidebar, Back would leave the app even with a page open below it.
        .onExitCommand(perform: closeTopPage)
        .onReceive(NotificationCenter.default.publisher(for: .tvShowLibrarySection)) { note in
            guard let raw = note.userInfo?["section"] as? String,
                let section = LibraryView.LibrarySection(rawValue: raw)
            else { return }
            paths[.library(section)] = []
            pick(.library(section))
        }
        // The empty states' "Search" buttons.
        .onReceive(NotificationCenter.default.publisher(for: .navigateToSearch)) { _ in
            selectedTab = .search
        }
        .onReceive(NotificationCenter.default.publisher(for: .activeChannelDidChange)) { _ in
            // The pages left open are the last channel's.
            paths = [:]
            selectedTab = .home
        }
        #if DEBUG
        // Testing only (no remote in automated runs): `--uitesting-deeplink-video=<id>` opens the player.
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            if let arg = args.first(where: { $0.hasPrefix("--uitesting-deeplink-video=") }) {
                player.play(
                    Video(id: String(arg.dropFirst("--uitesting-deeplink-video=".count)), title: "", channelTitle: ""))
            }
        }
        #endif
        .presentsVideoPlayer(player)
        .environment(\.sidebarFocusReturn, focusReturn)
    }

    /// The sidebar sets it on every click, also on the section already open.
    private var selection: Binding<AppSection> {
        Binding(get: { selectedTab }, set: { pick($0) })
    }

    private func pick(_ section: AppSection) {
        focusReturn.sectionPicked()
        if section == selectedTab, let closePages { return closePages() }
        picks[section, default: 0] += 1
        selectedTab = section
    }

    private func tab(_ section: AppSection) -> some TabContent<AppSection> {
        Tab(value: section, role: section == .search ? .search : nil) {
            if section == .settings {
                NavigationStack(path: $settingsPath) { SettingsView(path: $settingsPath) }
                    .id(settingsStackID)
            } else {
                NavigationStack(path: path(for: section)) {
                    destination(for: section)
                        .sidebarPageLabel(section)
                        .appRoutes(path(for: section))
                }
            }
        } label: {
            Label(section.title, systemImage: section.icon)
        }
    }

    private func resetSettings() {
        settingsPath = []
        settingsStackID = UUID()
    }

    /// Closes the selected tab's top page; nil at its top level, where Back leaves the app.
    private var closeTopPage: (() -> Void)? {
        if selectedTab == .settings {
            return settingsPath.isEmpty ? nil : { _ = settingsPath.popLast() }
        }
        return path(for: selectedTab).wrappedValue.isEmpty ? nil : { _ = paths[selectedTab]?.popLast() }
    }

    /// Closes all pages the selected tab has open; nil at its top level.
    private var closePages: (() -> Void)? {
        guard closeTopPage != nil else { return nil }
        return {
            settingsPath = []
            paths[selectedTab] = []
        }
    }

    private func path(for section: AppSection) -> Binding<[AppRoute]> {
        Binding(get: { paths[section] ?? [] }, set: { paths[section] = $0 })
    }

    @ViewBuilder private func destination(for section: AppSection) -> some View {
        switch section {
        case .home: TVHomeView(picks: picks[.home, default: 0])
        case .search: TVSearchView()
        case .library(let section): LibraryView(section: section, picks: picks[.library(section), default: 0])
        case .settings: SettingsView(path: $settingsPath)
        }
    }
}
