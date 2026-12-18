import SmartTubeCore
import SwiftUI

extension Notification.Name {
    /// The Home tab was clicked while already selected: scroll to the top; at the top, reload.
    static let tvHomeTabReselected = Notification.Name("com.smarttube.tvHomeTabReselected")
    /// Open the Library tab on a chip. userInfo: `["section": LibraryView.LibrarySection.rawValue]`.
    static let tvShowLibrarySection = Notification.Name("com.smarttube.tvShowLibrarySection")
}

// MARK: - TVHomeView
//
// tvOS Home: featured videos on top, then rows (Continue Watching, New from Subscriptions,
// Shorts, Playlists) and, last, the endless Recommended for You grid. One vertical scroll view, so
// the system tab bar hides as soon as focus moves into the rows.

struct TVHomeView: View {
    @Environment(AuthService.self) private var auth
    @Environment(TVHomeFeedViewModel.self) private var vm
    @Environment(SettingsStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.videoPlayer) private var player
    @Environment(\.navigate) private var navigate
    @State private var showSignIn = false
    /// Home is scrolled to (or near) the top, so clicking the Home tab again reloads.
    @State private var isAtTop = true
    /// A reload the user asked for: shows the Refreshing badge until it finishes.
    @State private var isManualRefresh = false

    private static let topID = "tvHome.top"
    /// How far down still counts as the top: the featured card can sit a little below it.
    private static let atTopTolerance: CGFloat = 200
    /// Room for the tab bar above a Home that doesn't start with the featured artwork.
    private static let tabBarClearance: CGFloat = 140
    private static let refreshBadgeMinimum: Duration = .seconds(1.2)

    var body: some View {
        let thumbnails = ThumbnailOptions(store.settings)
        // Without featured videos, the sign-in banner or the first row is at the top.
        let topRowID = vm.feed.featured.isEmpty && auth.isSignedIn ? vm.feed.rows.first?.id : nil
        return ScrollViewReader { proxy in
            let scrollToTop = { withAnimation { proxy.scrollTo(Self.topID, anchor: .top) } }
            ScrollView(.vertical) {
                // The stack is its own scroll anchor: a view above it, even an empty one, added
                // the scroll view's spacing and left a strip above the artwork.
                LazyVStack(alignment: .leading, spacing: 40) {
                    if !vm.feed.featured.isEmpty {
                        TVFeaturedView(
                            items: vm.feed.featured,
                            onPlay: { play($0) },
                            onFocusEnter: scrollToTop,
                            isPaused: player?.video != nil)
                    }
                    // Below the featured video, not above it: Down from the tab bar then reaches
                    // the featured video and the banner in screen order, and the banner is what
                    // shows below the artwork.
                    if !auth.isSignedIn {
                        signInBanner
                            .onFocusEnter(vm.feed.featured.isEmpty ? scrollToTop : nil)
                    }
                    ForEach(vm.feed.rows) { row in
                        if row.kind == .recommended {
                            TVHomeGridLines(
                                row: row,
                                age: Bindable(store).settings.tvRecommendedAge,
                                onSelectVideo: { play($0) },
                                onNearEnd: { vm.loadMoreRecommended() },
                                onHeaderFocus: row.id == topRowID ? scrollToTop : nil)
                        } else {
                            TVHomeRowView(
                                row: row, thumbnails: thumbnails,
                                onSelectVideo: { play($0) },
                                onSelectPlaylist: { navigate?(.playlist(id: $0.id, title: $0.title)) },
                                onSeeAll: seeAllAction(for: row)
                            )
                            .equatable()
                            .onFocusEnter(row.id == topRowID ? scrollToTop : nil)
                        }
                    }
                }
                .padding(.top, vm.feed.featured.isEmpty ? Self.tabBarClearance : 0)
                .padding(.bottom, 60)
                .id(Self.topID)
            }
            // The featured artwork runs under the glass tab bar.
            .ignoresSafeArea(edges: [.horizontal, .top])
            .accessibilityIdentifier(AccessibilityID.homeFeed)
            .overlay { emptyState }
            .overlay(alignment: .top) { refreshingBadge }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top < Self.atTopTolerance
            } action: { _, atTop in
                isAtTop = atTop
            }
            // Like the Apple TV app: the first click goes back to the top, a click at the top
            // reloads (tvOS has no pull-to-refresh).
            .onReceive(NotificationCenter.default.publisher(for: .tvHomeTabReselected)) { _ in
                if isAtTop {
                    isManualRefresh = true
                    vm.load()
                } else {
                    scrollToTop()
                }
            }
            // A first paint can take well under a second: keep the badge up long enough to read.
            .task(id: isManualRefresh && !vm.isLoading) {
                guard isManualRefresh, !vm.isLoading else { return }
                try? await Task.sleep(for: Self.refreshBadgeMinimum)
                guard !Task.isCancelled else { return }
                withAnimation { isManualRefresh = false }
            }
        }
        .sheet(isPresented: $showSignIn) { SignInView() }
        .task(id: auth.accessToken) {
            vm.showFeatured = store.settings.tvShowFeatured
            vm.enabledRows = store.settings.tvHomeRows
            apply(FeedFilter(store.settings, for: .home))
            vm.recommendedAge = store.settings.tvRecommendedAge
            await vm.updateAuthToken(auth.accessToken)
        }
        // Back from the player or another tab: the app can stay in the foreground for days.
        .onAppear { vm.refreshIfStale() }
        // Back from the player: the video just watched belongs in Continue Watching.
        .onChange(of: player?.video) { old, new in
            if old != nil, new == nil { vm.refreshContinueWatching() }
        }
        .onChange(of: store.settings.tvShowFeatured) { _, show in vm.showFeatured = show }
        .onChange(of: store.settings.tvHomeRows) { _, rows in vm.enabledRows = rows }
        .onChange(of: FeedFilter(store.settings, for: .home)) { _, filter in apply(filter) }
        .onChange(of: store.settings.tvRecommendedAge) { _, age in vm.recommendedAge = age }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { vm.refreshIfStale() }
        }
    }

    // MARK: - Pieces

    private var signInBanner: some View {
        HStack(spacing: 24) {
            Image(systemName: AppSymbol.personCircleQuestion)
                .font(.title)
            Text("Sign in to see your subscriptions, history and playlists.")
                .font(.headline)
            Spacer()
            Button("Sign In") { showSignIn = true }
                .primaryActionButtonStyle()
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 24)
        // Part of the page, not glass: its Sign In button is the glass, and glass on glass
        // would hide it.
        .background(.fill.tertiary, in: .rect(cornerRadius: TVCornerRadius.panel))
        .padding(.horizontal, TVHomeRowView.horizontalInset)
        .focusSection()
        .accessibilityIdentifier(AccessibilityID.homeSignInBanner)
    }

    /// Shown during a reload the user asked for, below the tab bar.
    @ViewBuilder private var refreshingBadge: some View {
        if isManualRefresh, !vm.feed.rows.isEmpty {
            HStack(spacing: 16) {
                ProgressView()
                Text("Refreshing")
                    .font(.headline)
            }
            .glassCapsule()
            .padding(.top, Self.tabBarClearance)
            .transition(.opacity)
            .accessibilityIdentifier(AccessibilityID.homeRefreshing)
        }
    }

    @ViewBuilder private var emptyState: some View {
        switch vm.emptyReason {
        case .loading:
            ProgressView()
        case .failed:
            ContentUnavailableView {
                Label("Couldn't Load Your Feed", systemImage: AppSymbol.warning)
            } description: {
                Text("Check your connection and try again.")
            } actions: {
                Button("Try Again") { vm.load() }
                    .primaryActionButtonStyle()
            }
        case .nothingToShow:
            ContentUnavailableView {
                Label("Nothing to Show", systemImage: AppSymbol.home)
            } description: {
                Text("Turn on more rows in Settings › Home & Feeds › Home Rows.")
            }
        case nil:
            EmptyView()
        }
    }

    // MARK: - Actions

    private func seeAllAction(for row: HomeRow) -> () -> Void {
        switch row.kind {
        case .continueWatching: return { showLibrary(.history) }
        case .subscriptions: return { showLibrary(.subscriptions) }
        case .playlists: return { showLibrary(.playlists) }
        case .shorts, .recommended: return { navigate?(.homeSeeAll(rowID: row.id)) }
        }
    }

    private func showLibrary(_ section: LibraryView.LibrarySection) {
        NotificationCenter.default.post(
            name: .tvShowLibrarySection, object: nil, userInfo: ["section": section.rawValue])
    }

    /// Home leaves out what the filter does row by row (the Shorts row goes with Hide Shorts).
    private func apply(_ filter: FeedFilter) {
        vm.hideShorts = filter.hidesShorts
        vm.blockedChannelIDs = filter.blockedChannelIDs
    }

    private func play(_ video: Video) {
        TVHomeView.open(video, player: player, navigate: navigate)
    }

    /// A playlist's card (in Recommended) opens the playlist; a video plays.
    static func open(_ video: Video, player: VideoPlayerPresenter?, navigate: NavigateAction?) {
        if video.playlistId == video.id, let playlistId = video.playlistId {
            navigate?(.playlist(id: playlistId, title: video.title))
        } else {
            player?.play(video)
        }
    }
}

// MARK: - Focus at the top

extension View {
    /// Runs `action` when focus moves into this view. For whatever is at the top of Home: coming
    /// back up, tvOS scrolls only until the focused card shows, and the tab bar, which moves with
    /// the scroll view, stays partly off the screen.
    func onFocusEnter(_ action: (() -> Void)?) -> some View {
        modifier(FocusEnterModifier(action: action))
    }
}

private struct FocusEnterModifier: ViewModifier {
    let action: (() -> Void)?
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .onChange(of: isFocused) { _, focused in
                if focused { action?() }
            }
    }
}

// MARK: - See All (Shorts, Recommended)

struct TVHomeSeeAllView: View {
    let rowID: String
    @Environment(TVHomeFeedViewModel.self) private var vm
    @Environment(\.videoPlayer) private var player
    @Environment(\.navigate) private var navigate

    var body: some View {
        let row = vm.feed.rows.first { $0.id == rowID }
        let videos = row?.videos ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(LocalizedStringKey(row?.title ?? ""))
                    .font(.title2.weight(.bold))
                VideoGrid(
                    videos: videos, kind: row?.kind == .shorts ? .shorts : .video(),
                    onSelect: { TVHomeView.open($0, player: player, navigate: navigate) },
                    onNearEnd: row?.kind == .recommended ? { vm.loadMoreRecommended() } : nil)
            }
            .padding(.horizontal, TVHomeRowView.horizontalInset)
        }
    }
}
