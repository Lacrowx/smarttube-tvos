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
    @State private var themeMemory = ThemeMemory()

    public init() {}

    public var body: some View {
        Group {
            MainTVTabView()
                .tvCardPresenter(cardPresenter, api: api)
                .tvAppUpdates()
                .background(TVLongPressScrollStopper())
                .background(TopShelfPublisher())
        }
        .tint(store.settings.accentColor.color)
        .background(AppearanceReader { themeMemory.appShows($0, theme: store.settings.themeName) })
        .onChange(of: store.settings.themeName) { themeMemory.themeChanged(from: $0, to: $1) }
        .preferredColorScheme(store.settings.themeName.colorScheme ?? themeMemory.restoring)
        .environment(\.systemColorScheme, themeMemory.systemScheme)
        // Settings → Display Mode: the TV mode the app asks for, in menus and while playing.
        .onChange(of: store.settings.tvDisplayMode, initial: true) { _, mode in
            PlayerDisplayMatcher.shared.setMode(mode)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .background { TVCapabilities.shared.forget() } else { TVCapabilities.shared.read() }
            if phase == .active { PlayerDisplayMatcher.shared.sceneBecameActive() }
        }
    }
}

// MARK: - AppSection

enum AppSection: Hashable {
    case home
    case search
    case library(LibraryView.LibrarySection)
    case live
    case settings
    case channel(id: String, title: String)
    case playlist(id: String, title: String)
    /// Picking it plays the video: it has no page.
    case video(id: String, title: String)

    var title: String {
        switch self {
        case .home: String(localized: "Home")
        case .search: String(localized: "Search")
        case .library(let section): section.title
        case .live: String(localized: "Live")
        case .settings: String(localized: "Settings")
        case .channel(_, let title), .playlist(_, let title), .video(_, let title): title
        }
    }

    var icon: String {
        switch self {
        case .home: AppSymbol.home
        case .search: AppSymbol.search
        case .library(let section): section.icon
        case .live: AppSymbol.live
        case .settings: AppSymbol.settings
        case .channel: AppSymbol.personCircle
        case .playlist: AppSymbol.playlistEmpty
        case .video: AppSymbol.pinnedVideo
        }
    }

    var hasPage: Bool {
        if case .video = self { return false }
        return true
    }
}

extension AppSection {
    private var id: String {
        switch self {
        case .home: "home"
        case .search: "search"
        case .library(let section): "library.\(section.rawValue)"
        case .live: "live"
        case .settings: "settings"
        case .channel(let id, _): "channel.\(id)"
        case .playlist(let id, _): "playlist.\(id)"
        case .video(let id, _): "video.\(id)"
        }
    }

    /// Without the title, which can change while the page is open.
    static func == (one: AppSection, other: AppSection) -> Bool { one.id == other.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - MainTVTabView  (tvOS)
// The system sidebar: it opens from the left edge and closes to a label while focus is in the page.
// Its entries are the viewer's (Settings › Interface › Sidebar); Settings is always there, after them
// and above the Pinned heading.
// Each section contains a NavigationStack so drill-down is available within it.

struct MainTVTabView: View {
    /// The section picked last, at first the top one; while it is nil or no longer in the sidebar, the
    /// top one is open.
    @State private var pickedTab: AppSection?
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
    /// What the sidebar showed last, so the open page keeps its place in it when it is taken out.
    @State private var shownSidebar: SidebarSections?
    @Environment(SettingsStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.innerTubeAPI) private var api

    var body: some View {
        TabView(selection: selection) {
            ForEach(sidebar.entries, id: \.self) { tab($0) }
            // With the app's pages: the pinned entries' heading would take it in if it came after them.
            tab(.settings)
            if !sidebar.pinned.isEmpty {
                TabSection("Pinned") {
                    ForEach(sidebar.pinned, id: \.self) { tab($0) }
                }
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
        .onChange(of: sidebar, initial: true) { _, shown in
            shownSidebar = shown
            // Later another entry can come to the top, which must not take over from the open page.
            if pickedTab == nil { pickedTab = AppSection.open(nil, in: shown.all) }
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
            showLibrary(section)
        }
        // The empty states' "Search" buttons.
        .onReceive(NotificationCenter.default.publisher(for: .navigateToSearch)) { _ in
            if sections.contains(.search) { pickedTab = .search }
        }
        .onReceive(NotificationCenter.default.publisher(for: .activeChannelDidChange)) { _ in
            // The pages left open are the last channel's.
            paths = [:]
            pickedTab = AppSection.open(nil, in: AppSection.sidebar(store.settings).all)
        }
        // Picked in the Top Shelf.
        .onOpenURL { url in
            guard let id = VideoLink.videoID(in: url) else { return }
            player.playFromOutside(Video(id: id, title: "", channelTitle: ""))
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

    private var sidebar: SidebarSections {
        let entries = AppSection.sidebar(store.settings)
        guard let shownSidebar else { return entries }
        return entries.keeping(AppSection.open(pickedTab, in: shownSidebar.all), from: shownSidebar)
    }

    /// In the order the sidebar shows them.
    private var sections: [AppSection] { sidebar.all }

    private var selectedTab: AppSection { AppSection.open(pickedTab, in: sections) }

    /// The sidebar sets it on every click, also on the section already open.
    private var selection: Binding<AppSection> {
        Binding(get: { selectedTab }, set: { pick($0) })
    }

    private func pick(_ section: AppSection) {
        if case .video(let id, let title) = section {
            return player.play(Video(id: id, title: title, channelTitle: ""))
        }
        focusReturn.sectionPicked()
        if section == selectedTab, let closePages { return closePages() }
        picks[section, default: 0] += 1
        pickedTab = section
    }

    /// Home's See All: the section in the sidebar, or a page on top of Home's when it isn't there.
    private func showLibrary(_ section: LibraryView.LibrarySection) {
        paths[.library(section)] = []
        if sections.contains(.library(section)) { return pick(.library(section)) }
        guard selectedTab != .settings else { return }
        paths[selectedTab, default: []].append(.library(section))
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
        case .live: TVLiveView(picks: picks[.live, default: 0])
        case .settings: SettingsView(path: $settingsPath)
        case .channel(let id, _): ChannelView(channelId: id, api: api)
        case .playlist(let id, let title): PlaylistView(playlistId: id, playlistTitle: title)
        case .video: EmptyView()
        }
    }
}
