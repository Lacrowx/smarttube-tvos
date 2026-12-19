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

enum AppSection: String, CaseIterable, Identifiable {
    case home = "Home"
    case search = "Search"
    case library = "Library"
    case settings = "Settings"

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .home: "Home"
        case .search: "Search"
        case .library: "Library"
        case .settings: "Settings"
        }
    }

    var icon: String {
        switch self {
        case .home: return AppSymbol.home
        case .search: return AppSymbol.search
        case .library: return AppSymbol.library
        case .settings: return AppSymbol.settings
        }
    }
}

// MARK: - MainTVTabView  (tvOS)
// Top-bar TabView is the Apple-recommended navigation pattern for Apple TV.
// Each tab contains a NavigationStack so drill-down is available within each section.

struct MainTVTabView: View {
    @State private var selectedTab: AppSection = .home
    /// Set by Home's See All to open a Library chip.
    @State private var requestedLibrarySection: LibraryView.LibrarySection?
    /// Changes when the Settings tab is left, so coming back starts at its top level instead
    /// of inside the category page that was open.
    @State private var settingsStackID = UUID()
    /// What each tab's stack has pushed.
    @State private var paths: [AppSection: [AppRoute]] = [:]
    @State private var settingsPath: [SettingsRoute] = []
    /// The one player presenter, for every tab.
    @State private var player = VideoPlayerPresenter()
    @Environment(SettingsStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $selectedTab) {
            ForEach(AppSection.allCases) { section in
                Tab(value: section, role: section == .search ? .search : nil) {
                    if section == .settings {
                        NavigationStack(path: $settingsPath) { SettingsView() }
                            .environment(
                                \.openSettingsChoice, OpenSettingsChoiceAction { settingsPath.append(.choice($0)) }
                            )
                            .id(settingsStackID)
                            .toggleStyle(PlatterLabelToggleStyle())
                    } else {
                        NavigationStack(path: path(for: section)) {
                            destination(for: section).appRoutes(path(for: section))
                        }
                    }
                } label: {
                    Label(section.title, systemImage: section.icon)
                }
            }
        }
        .onChange(of: selectedTab) { old, _ in
            if old == .settings { resetSettings() }
        }
        // Whoever opens the app next has to enter the PIN, also when Settings was left open.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, store.settings.settingsPINHash != nil { resetSettings() }
        }
        // With focus in the tab bar, Back would leave the app even with a page open below it.
        .onExitCommand(perform: closeTopPage)
        // Clicking the selected Home tab again scrolls Home to the top, then reloads it.
        .background(
            TVTabReselectDetector {
                guard selectedTab == .home else { return }
                NotificationCenter.default.post(name: .tvHomeTabReselected, object: nil)
            }
        )
        .onReceive(NotificationCenter.default.publisher(for: .tvShowLibrarySection)) { note in
            guard let raw = note.userInfo?["section"] as? String,
                let section = LibraryView.LibrarySection(rawValue: raw)
            else { return }
            requestedLibrarySection = section
            paths[.library] = []
            selectedTab = .library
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

    private func path(for section: AppSection) -> Binding<[AppRoute]> {
        Binding(get: { paths[section] ?? [] }, set: { paths[section] = $0 })
    }

    @ViewBuilder private func destination(for section: AppSection) -> some View {
        switch section {
        case .home: TVHomeView()
        case .search: TVSearchView()
        case .library: LibraryView(requestedSection: $requestedLibrarySection)
        case .settings: SettingsView()
        }
    }
}
