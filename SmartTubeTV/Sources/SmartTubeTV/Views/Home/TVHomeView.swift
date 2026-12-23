import SmartTubeCore
import SwiftUI

extension Notification.Name {
    /// Open a Library section. userInfo: `["section": LibraryView.LibrarySection.rawValue]`.
    static let tvShowLibrarySection = Notification.Name("com.smarttube.tvShowLibrarySection")
}

// MARK: - TVHomeView
//
// tvOS Home: featured videos on top, then the rows of the viewer's layout; Recommended for You is an
// endless grid when it is the last. One vertical scroll view, so the sidebar's label scrolls away as
// soon as focus moves into the rows.

struct TVHomeView: View {
    /// How often Home was picked in the sidebar.
    let picks: Int
    @Environment(\.cardSize) private var cardSize
    @Environment(AuthService.self) private var auth
    @Environment(TVHomeFeedViewModel.self) private var vm
    @Environment(SettingsStore.self) private var store
    @Environment(AIChannelStore.self) private var aiChannels
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.videoPlayer) private var player
    @Environment(\.navigate) private var navigate
    @State private var showSignIn = false
    /// Home is scrolled to (or near) the top, so picking Home again reloads.
    @State private var isAtTop = true
    /// A reload the user asked for: shows the Refreshing badge until it finishes.
    @State private var isManualRefresh = false

    /// Changes to start Home afresh at the top.
    @State private var scrollID = UUID()

    private static let topID = "tvHome.top"
    /// How far down still counts as the top: the featured card can sit a little below it.
    private static let atTopTolerance: CGFloat = 200
    /// Room for the sidebar's label above a Home that doesn't start with the featured artwork.
    static let sidebarLabelClearance: CGFloat = 140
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
                LazyVStack(alignment: .leading, spacing: cardSize.spacing) {
                    if !vm.feed.featured.isEmpty {
                        TVFeaturedView(
                            items: vm.feed.featured,
                            onPlay: { play($0) },
                            onFocusEnter: scrollToTop,
                            isPaused: player?.video != nil)
                    }
                    // Below the featured video, not above it: Down then reaches the
                    // featured video and the banner in screen order, and the banner is what
                    // shows below the artwork.
                    if !auth.isSignedIn {
                        signInBanner
                            .onFocusEnter(vm.feed.featured.isEmpty ? scrollToTop : nil)
                    }
                    ForEach(vm.feed.rows) { row in
                        if row.isGrid {
                            TVHomeGridLines(
                                row: row, columns: store.settings.tvHomeGridColumns,
                                age: Bindable(store).settings.tvRecommendedAge,
                                onSelectVideo: { play($0) },
                                onNearEnd: { vm.loadMoreRecommended() },
                                onHeaderFocus: row.id == topRowID ? scrollToTop : nil)
                        } else {
                            TVHomeRowView(
                                row: row, thumbnails: thumbnails, cardSize: cardSize,
                                seeAllPosition: store.settings.tvHomeSeeAll,
                                age: row.kind == .recommended ? Bindable(store).settings.tvRecommendedAge : nil,
                                onSelectVideo: { play($0, in: row) },
                                onSelectPlaylist: { navigate?(.playlist(id: $0.id, title: $0.title)) },
                                onSeeAll: seeAllAction(for: row),
                                onEmpty: { vm.loadMoreRecommended() }
                            )
                            .equatable()
                            .onFocusEnter(row.id == topRowID ? scrollToTop : nil)
                        }
                    }
                }
                .padding(.top, vm.feed.featured.isEmpty ? Self.sidebarLabelClearance : 0)
                .padding(.bottom, 60)
                .id(Self.topID)
            }
            // The featured artwork runs under the sidebar and its label.
            .ignoresSafeArea(edges: [.horizontal, .top])
            .accessibilityIdentifier(AccessibilityID.homeFeed)
            .overlay { emptyState }
            .overlay(alignment: .top) { refreshingBadge }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top < Self.atTopTolerance
            } action: { _, atTop in
                isAtTop = atTop
            }
            // A first paint can take well under a second: keep the badge up long enough to read.
            .task(id: isManualRefresh && !vm.isLoading) {
                guard isManualRefresh, !vm.isLoading else { return }
                try? await Task.sleep(for: Self.refreshBadgeMinimum)
                guard !Task.isCancelled else { return }
                withAnimation { isManualRefresh = false }
            }
        }
        .id(scrollID)
        // Like the Apple TV app: the first click goes back to the top, a click at the top
        // reloads (tvOS has no pull-to-refresh).
        .onChange(of: picks) {
            if isAtTop {
                isManualRefresh = true
                vm.load()
            } else {
                // Scrolling alone isn't enough: closing the sidebar puts focus back on the card it
                // left, and tvOS scrolls down to that again.
                scrollID = UUID()
            }
        }
        .sheet(isPresented: $showSignIn) { SignInView() }
        .task(id: auth.accessToken) {
            vm.showFeatured = store.settings.tvShowFeatured
            vm.layout = store.settings.tvHomeLayout
            vm.topShelf = store.settings.tvTopShelf
            vm.filter = filter
            vm.recommendedAge = store.settings.tvRecommendedAge
            vm.moreResolutionBadges = store.settings.moreResolutionBadges
            await vm.updateAuthToken(auth.tokenForFeeds())
        }
        // Back from the player or another tab: the app can stay in the foreground for days.
        .onAppear { vm.refreshIfStale() }
        // Back from the player: the video just watched belongs in Continue Watching.
        .onChange(of: player?.video) { old, new in
            if old != nil, new == nil { vm.refreshContinueWatching() }
        }
        .onChange(of: store.settings.tvShowFeatured) { _, show in vm.showFeatured = show }
        .onChange(of: store.settings.tvHomeLayout) { _, layout in vm.layout = layout }
        .onChange(of: store.settings.tvTopShelf) { _, layout in vm.topShelf = layout }
        .onChange(of: filter) { _, filter in vm.filter = filter }
        .onChange(of: store.settings.tvRecommendedAge) { _, age in vm.recommendedAge = age }
        .onChange(of: store.settings.moreResolutionBadges) { _, more in vm.moreResolutionBadges = more }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { vm.refreshIfStale() }
        }
    }

    private var filter: FeedFilter {
        FeedFilter(store.settings, for: .home, aiChannels: aiChannels.matches)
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

    /// Shown during a reload the user asked for, below the sidebar's label.
    @ViewBuilder private var refreshingBadge: some View {
        if isManualRefresh, !vm.feed.rows.isEmpty {
            HStack(spacing: 16) {
                ProgressView()
                Text("Refreshing")
                    .font(.headline)
            }
            .glassCapsule()
            .padding(.top, Self.sidebarLabelClearance)
            .transition(.opacity)
            .accessibilityIdentifier(AccessibilityID.homeRefreshing)
        }
    }

    @ViewBuilder private var emptyState: some View {
        switch vm.emptyReason {
        case .loading:
            ProgressView()
        case .failed:
            LoadFailedView(title: "Couldn't Load Your Feed") { vm.load() }
        case .nothingToShow:
            EmptyStateView(
                symbol: AppSymbol.home, title: "Nothing to Show",
                message: "Turn on more rows in Settings › Interface › Home Layout.")
        case nil:
            EmptyView()
        }
    }

    // MARK: - Actions

    private func seeAllAction(for row: HomeRow) -> () -> Void {
        switch row.source {
        case .builtIn(.continueWatching): return { showLibrary(.history) }
        case .builtIn(.subscriptions): return { showLibrary(.subscriptions) }
        case .builtIn(.playlists): return { showLibrary(.playlists) }
        case .builtIn(.shorts), .builtIn(.recommended), .topic:
            return { navigate?(.homeSeeAll(rowID: row.id)) }
        case .channel(let id, _): return { navigate?(.channel(id: id)) }
        case .playlist(let id, let title): return { navigate?(.playlist(id: id, title: title)) }
        }
    }

    private func showLibrary(_ section: LibraryView.LibrarySection) {
        NotificationCenter.default.post(
            name: .tvShowLibrarySection, object: nil, userInfo: ["section": section.rawValue])
    }

    /// In a playlist's row the rest of the playlist follows, as on its page.
    private func play(_ video: Video, in row: HomeRow) {
        guard case .playlist = row.source, let index = row.videos.firstIndex(of: video) else { return play(video) }
        player?.play(video, queue: row.videos, at: index)
    }

    private func play(_ video: Video) {
        TVHomeView.open(video, player: player, navigate: navigate)
    }

    /// A playlist's card (in Recommended) opens the playlist; a video plays.
    static func open(_ video: Video, player: VideoPlayerPresenter?, navigate: NavigateAction?) {
        if video.isPlaylist {
            navigate?(.playlist(id: video.id, title: video.title))
        } else {
            player?.play(video)
        }
    }
}

// MARK: - Focus at the top

extension View {
    /// Runs `action` when focus moves into this view. For whatever is at the top of Home: coming
    /// back up, tvOS scrolls only until the focused card shows, and the sidebar's label, which moves
    /// with the scroll view, stays partly off the screen.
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

// MARK: - See All (Shorts, Recommended, topics)

struct TVHomeSeeAllView: View {
    let rowID: String
    @Environment(SettingsStore.self) private var store
    @Environment(TVHomeFeedViewModel.self) private var vm
    @Environment(\.videoPlayer) private var player
    @Environment(\.navigate) private var navigate

    var body: some View {
        let row = vm.feed.rows.first { $0.id == rowID }
        let videos = row?.videos ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                row.map { store.settings.tvHomeLayout.title(of: $0.source) }
                    .font(.title2.weight(.bold))
                VideoGrid(
                    videos: videos, kind: row?.kind == .shorts ? .shorts : .video(),
                    onSelect: { TVHomeView.open($0, player: player, navigate: navigate) },
                    onNearEnd: { loadMore(of: row) })
            }
            .padding(.horizontal, TVHomeRowView.horizontalInset)
        }
    }

    private func loadMore(of row: HomeRow?) {
        switch row?.source {
        case .builtIn(.recommended): vm.loadMoreRecommended()
        case .topic?: row.map { vm.loadMoreOwnRow($0.source) }
        default: break
        }
    }
}
