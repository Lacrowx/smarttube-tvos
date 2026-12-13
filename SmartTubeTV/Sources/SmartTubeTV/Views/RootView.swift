import OSLog
import SmartTubeCore
import SwiftUI

private let rootLog = Logger(subsystem: "com.void.smarttube.app", category: "RootView")

// MARK: - RootView
//
// Entry point that decides whether to show the main tab UI or the
// sign-in screen.  On macOS it uses a sidebar-based navigation.

public struct RootView: View {
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(BrowseViewModel.self) private var browseVM
    @Environment(\.innerTubeAPI) private var api
    /// Shared download service — observed here so the completion alert is shown
    /// at a stable level unaffected by context menu dismiss animations on cards.
    @State private var cardDownloadAlertItem: DownloadAlertItem?
    @State private var isLandscapeLayout = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var cardPresenter = TVCardPresenter()

    public init() {}

    public var body: some View {
        @Bindable var browseVM = browseVM
        // Explicitly read cardDownloadService.state in body so SwiftUI's
        // @Observable tracking engine registers this view as a subscriber.
        // Without this, onChange(of: cardDownloadService.state) may not fire
        // when the state changes on an environment-injected @Observable object.
        Group {
            MainTVTabView()
                .tvCardPresenter(cardPresenter, api: api)
                .tvAppUpdates()
        }
        .environment(\.isLandscapeLayout, isLandscapeLayout)
        .onGeometryChange(for: Bool.self) {
            $0.size.width > $0.size.height
        } action: {
            isLandscapeLayout = $0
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
        .sheet(isPresented: .constant(!auth.isSignedIn && requiresAuth)) {
            // Sign-in prompt is shown as a dismissible sheet so users
            // can still browse without being signed in.
            SignInView()
        }
    }

    private var requiresAuth: Bool { false }  // guest browsing is allowed
}

// MARK: - AppSection

enum AppSection: String, CaseIterable, Identifiable {
    case home = "Home"
    case search = "Search"
    case library = "Library"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return AppSymbol.home
        case .search: return AppSymbol.search
        case .library: return AppSymbol.library
        case .settings: return AppSymbol.settings
        }
    }

    @MainActor @ViewBuilder
    func destination(api: InnerTubeAPI) -> some View {
        switch self {
        case .home: HomeView(api: api)
        case .search: SearchView()
        case .library: LibraryView()
        case .settings: SettingsView()
        }
    }
}

// MARK: - MainTabView  (iOS / iPadOS)

// Propagates the bottom safe-area inset (tab bar + home indicator) from inside a
// NavigationStack tab to the enclosing MainTabView so the mini player overlay can
// be positioned exactly at the top of the tab bar without hard-coding its height.
private struct TabBarBottomInsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct MainTabView: View {
    @State private var searchVM = SearchViewModel()
    @State private var selectedTab: AppSection = .home
    @State private var tabBarBottomInset: CGFloat = 0
    @Environment(\.innerTubeAPI) private var api
    @Environment(SettingsStore.self) private var store

    var body: some View {
        TabView(selection: $selectedTab) {
            ForEach(AppSection.allCases) { section in
                NavigationStack { section.destination(api: api) }
                    // Capture the bottom safe-area inset as seen from inside the tab
                    // (UITabBarController sets this to tab-bar height + home-indicator).
                    // The value is propagated up to tabBarBottomInset via PreferenceKey
                    // so the mini-player overlay can be positioned above the tab bar.
                    .background {
                        GeometryReader { geo in
                            Color.clear
                                .preference(
                                    key: TabBarBottomInsetKey.self,
                                    value: geo.safeAreaInsets.bottom
                                )
                        }
                    }
                    .tabItem { Label(section.rawValue, systemImage: section.icon) }
                    .tag(section)
                    .accessibilityIdentifier("tab.\(section.rawValue.lowercased())")
            }
        }
        .onPreferenceChange(TabBarBottomInsetKey.self) { tabBarBottomInset = $0 }
        .environment(searchVM)
        .onReceive(NotificationCenter.default.publisher(for: .navigateToSearch)) { _ in
            selectedTab = .search
        }
        .onReceive(NotificationCenter.default.publisher(for: .activeChannelDidChange)) { _ in
            selectedTab = .home
        }
    }
}

// MARK: - MainTVTabView  (tvOS)
// Top-bar TabView is the Apple-recommended navigation pattern for Apple TV.
// Each tab contains a NavigationStack so drill-down is available within each section.

struct MainTVTabView: View {
    @State private var searchVM = SearchViewModel()
    @State private var selectedTab: AppSection = .home
    /// Set by Home's See All to open a Library chip.
    @State private var requestedLibrarySection: LibraryView.LibrarySection?
    /// Changes when the Settings tab is left, so coming back starts at its top level instead
    /// of inside the category page that was open.
    @State private var settingsStackID = UUID()
    @Environment(\.innerTubeAPI) private var api

    var body: some View {
        TabView(selection: $selectedTab) {
            ForEach(AppSection.allCases) { section in
                Tab(value: section, role: section == .search ? .search : nil) {
                    NavigationStack { destination(for: section) }
                        .id(section == .settings ? settingsStackID.uuidString : section.rawValue)
                } label: {
                    Label(section.rawValue, systemImage: section.icon)
                }
            }
        }
        .environment(searchVM)
        .onChange(of: selectedTab) { old, _ in
            if old == .settings { settingsStackID = UUID() }
        }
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
            selectedTab = .library
        }
        // The empty states' "Search" buttons.
        .onReceive(NotificationCenter.default.publisher(for: .navigateToSearch)) { _ in
            selectedTab = .search
        }
        .onReceive(NotificationCenter.default.publisher(for: .activeChannelDidChange)) { _ in
            selectedTab = .home
        }
        #if DEBUG
        // Testing only (no remote in automated runs): `--uitesting-web-session-pairing` opens the
        // web-session pairing screen, `--uitesting-deeplink-video=<id>` opens the player.
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            showPairingForTesting = args.contains("--uitesting-web-session-pairing")
            if let arg = args.first(where: { $0.hasPrefix("--uitesting-deeplink-video=") }) {
                videoForTesting = Video(
                    id: String(arg.dropFirst("--uitesting-deeplink-video=".count)), title: "", channelTitle: "")
            }
        }
        .sheet(isPresented: $showPairingForTesting) { WebSessionPairingView() }
        // In its own NavigationStack (a separate presentation, not nested) so the player can
        // push the channel page, as it does from the feed.
        .fullScreenCover(item: $videoForTesting) { video in
            NavigationStack { PlayerView(video: video, api: api) }
        }
        #endif
    }

    @ViewBuilder private func destination(for section: AppSection) -> some View {
        switch section {
        case .home: TVHomeView(api: api)
        case .search: TVSearchView()
        case .library: LibraryView(requestedSection: $requestedLibrarySection)
        default: section.destination(api: api)
        }
    }

    #if DEBUG
    @State private var showPairingForTesting = false
    @State private var videoForTesting: Video?
    #endif
}

// MARK: - MainSidebarView  (macOS)

struct MainSidebarView: View {
    @Environment(AuthService.self) private var auth
    @Environment(BrowseViewModel.self) private var browseVM
    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @State private var searchVM = SearchViewModel()

    @State private var selectedSection: AppSection? = .home
    /// Set when the IFrame player hits a fatal embed error on the current video so we
    /// drop through to the standard PlayerView for that video only. Cleared when the
    /// video changes.
    @State private var tosPlayerFallbackVideoId: String? = nil

    var body: some View {
        @Bindable var browseVM = browseVM
        ZStack {
            NavigationSplitView {
                List(AppSection.allCases, selection: $selectedSection) { section in
                    Label(section.rawValue, systemImage: section.icon)
                        .tag(section)
                }
                .navigationTitle("SmartTube")
                if auth.isSignedIn {
                    Divider()
                    HStack {
                        AsyncImage(url: auth.accountAvatarURL) { img in
                            img.resizable()
                        } placeholder: {
                            Color.gray
                        }
                        .frame(width: 28, height: 28)
                        .clipShape(Circle())
                        Text(auth.accountName ?? "Account")
                            .font(.subheadline)
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
            } detail: {
                NavigationStack { (selectedSection ?? .home).destination(api: api) }
            }
            .environment(searchVM)
            .onReceive(NotificationCenter.default.publisher(for: .activeChannelDidChange)) { _ in
                selectedSection = .home
            }

            // Full-window player overlay — avoids macOS sheet coordinate issues that
            // prevent XCUITest click events from reaching controls inside a popover window.
            if let video = browseVM.deepLinkedVideo {
                PlayerView(video: video, api: api)
                    .environment(store)
                    .environment(auth)
                    .environment(browseVM)
                    .ignoresSafeArea()
            }
        }
        // When a different video is opened, clear the per-video fallback guard so
        // the next video gets a fresh attempt through the TOS player.
        .onChange(of: browseVM.deepLinkedVideo?.id) { _, newId in
            if newId != tosPlayerFallbackVideoId {
                tosPlayerFallbackVideoId = nil
            }
        }
    }
}
