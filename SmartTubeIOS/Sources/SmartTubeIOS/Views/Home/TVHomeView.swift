#if os(tvOS)
import SmartTubeIOSCore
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
// Because You Watched, Shorts, Playlists) and, last, the endless Recommended for You grid. One vertical scroll view, so
// the system tab bar hides as soon as focus moves into the rows. iOS keeps `HomeView`.

struct TVHomeView: View {
    let api: InnerTubeAPI

    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var vm: TVHomeFeedViewModel
    @State private var selectedVideo: Video?
    @State private var selectedPlaylist: PlaylistInfo?
    @State private var channelDestination: ChannelDestination?
    /// The `HomeRow.id` whose See All grid is open.
    @State private var seeAll: String?
    @State private var showSignIn = false
    /// Home is scrolled to (or near) the top, so clicking the Home tab again reloads.
    @State private var isAtTop = true
    /// A reload the user asked for: shows the Refreshing badge until it finishes.
    @State private var isManualRefresh = false

    private static let topID = "tvHome.top"
    /// How far down still counts as the top: the featured card can sit a little below it.
    private static let atTopTolerance: CGFloat = 200
    private static let refreshBadgeMinimum: Duration = .seconds(1.2)

    init(api: InnerTubeAPI) {
        self.api = api
        _vm = State(initialValue: TVHomeFeedViewModel(api: api))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                // Scroll anchor outside the stack, so the stack spacing doesn't push the
                // artwork below the top edge.
                Color.clear.frame(height: 0).id(Self.topID)
                LazyVStack(alignment: .leading, spacing: 40) {
                    if !auth.isSignedIn {
                        signInBanner
                    }
                    if !vm.feed.featured.isEmpty {
                        TVFeaturedView(
                            items: vm.feed.featured,
                            onPlay: { play($0, from: vm.feed.featured.map(\.video)) },
                            onFocusEnter: { withAnimation { proxy.scrollTo(Self.topID, anchor: .top) } })
                    }
                    ForEach(vm.feed.rows) { row in
                        if row.kind == .recommended {
                            TVHomeGridLines(
                                row: row,
                                onSelectVideo: { video, list in play(video, from: list) },
                                onNearEnd: { vm.loadMoreRecommended() })
                        } else {
                            TVHomeRowView(
                                row: row,
                                onSelectVideo: { video, list in play(video, from: list) },
                                onSelectPlaylist: { selectedPlaylist = $0 },
                                onSeeAll: seeAllAction(for: row),
                                onHide: row.relatedSourceID.map { id in
                                    { store.settings.tvHiddenBecauseYouWatched.insert(id) }
                                })
                        }
                    }
                }
                .padding(.bottom, 60)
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
                    withAnimation { proxy.scrollTo(Self.topID, anchor: .top) }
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
        .tvPlayerCover(item: $selectedVideo, api: api)
        .navigationDestination(item: $selectedPlaylist) { playlist in
            PlaylistView(playlistId: playlist.id, playlistTitle: playlist.title, api: api)
        }
        .navigationDestination(item: $channelDestination) { destination in
            ChannelView(channelId: destination.channelId)
        }
        .navigationDestination(item: $seeAll) { rowID in
            TVHomeSeeAllView(vm: vm, rowID: rowID) { video, list in play(video, from: list) }
        }
        .sheet(isPresented: $showSignIn) { SignInView() }
        .onReceive(NotificationCenter.default.publisher(for: .openChannel)) { note in
            guard let channelId = note.userInfo?["channelId"] as? String, !channelId.isEmpty else { return }
            channelDestination = ChannelDestination(channelId: channelId)
        }
        .task(id: auth.accessToken) {
            vm.enabledRows = store.settings.tvHomeRows
            vm.hideShorts = store.settings.hideShorts
            vm.hiddenRelatedSources = store.settings.tvHiddenBecauseYouWatched
            await vm.updateAuthToken(auth.accessToken)
        }
        // Back from the player or another tab: the app can stay in the foreground for days.
        .onAppear { vm.refreshIfStale() }
        // Back from the player: the video just watched belongs in Continue Watching.
        .onChange(of: selectedVideo) { old, new in
            if old != nil, new == nil { vm.refreshContinueWatching() }
        }
        .onChange(of: store.settings.tvHomeRows) { _, rows in vm.enabledRows = rows }
        .onChange(of: store.settings.tvHiddenBecauseYouWatched) { _, hidden in vm.hiddenRelatedSources = hidden }
        .onChange(of: store.settings.hideShorts) { _, hide in vm.hideShorts = hide }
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
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 32))
        .padding(.horizontal, TVHomeRowView.horizontalInset)
        .padding(.top, 140)  // below the tab bar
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
            .padding(.horizontal, 32)
            .padding(.vertical, 16)
            .glassEffect(.regular, in: Capsule())
            .padding(.top, auth.isSignedIn ? 140 : 300)  // below the tab bar (and the sign-in banner)
            .transition(.opacity)
            .accessibilityIdentifier(AccessibilityID.homeRefreshing)
        }
    }

    @ViewBuilder private var emptyState: some View {
        if vm.feed.featured.isEmpty && vm.feed.rows.isEmpty {
            if vm.isLoading || vm.loadedAt == nil {
                ProgressView()
            } else {
                ContentUnavailableView {
                    Label("Couldn't Load Your Feed", systemImage: AppSymbol.warning)
                } description: {
                    Text("Check your connection and try again.")
                } actions: {
                    Button("Try Again") { vm.load() }
                        .primaryActionButtonStyle()
                }
            }
        }
    }

    // MARK: - Actions

    private func seeAllAction(for row: HomeRow) -> () -> Void {
        switch row.kind {
        case .continueWatching: return { showLibrary(.history) }
        case .subscriptions: return { showLibrary(.subscriptions) }
        case .playlists: return { showLibrary(.playlists) }
        case .shorts, .recommended, .becauseYouWatched: return { seeAll = row.id }
        }
    }

    private func showLibrary(_ section: LibraryView.LibrarySection) {
        NotificationCenter.default.post(
            name: .tvShowLibrarySection, object: nil, userInfo: ["section": section.rawValue])
    }

    private func play(_ video: Video, from list: [Video]) {
        if video.playlistId == video.id, let playlistId = video.playlistId {
            selectedPlaylist = PlaylistInfo(id: playlistId, title: video.title)
        } else {
            selectedVideo = video
        }
    }
}

// MARK: - See All (Shorts, Recommended, Because You Watched)

private struct TVHomeSeeAllView: View {
    let vm: TVHomeFeedViewModel
    let rowID: String
    let onSelect: (Video, [Video]) -> Void

    var body: some View {
        let row = vm.feed.rows.first { $0.id == rowID }
        let videos = row?.allVideos ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(row?.title ?? "")
                    .font(.title2.weight(.bold))
                if row?.kind == .shorts {
                    shortsGrid(videos)
                } else {
                    VideoGridSection(
                        videos: videos, onSelect: { onSelect($0, videos) },
                        loadMore: row?.kind == .recommended ? { vm.loadMoreRecommended() } : nil)
                }
            }
            .padding(.horizontal, TVHomeRowView.horizontalInset)
        }
    }

    /// Shorts stay portrait, as in their Home row: lines of `shortsColumns`.
    private func shortsGrid(_ videos: [Video]) -> some View {
        LazyVStack(alignment: .leading, spacing: TVHomeRowView.cardSpacing) {
            ForEach(Array(stride(from: 0, to: videos.count, by: Self.shortsColumns)), id: \.self) { start in
                HStack(spacing: TVHomeRowView.cardSpacing) {
                    ForEach(videos[start..<min(start + Self.shortsColumns, videos.count)]) { video in
                        ShortsCardView(video: video, onTap: { onSelect(video, videos) })
                            .frame(width: TVHomeRowView.shortsCardWidth, height: TVHomeRowView.shortsCardWidth * 16 / 9)
                            .accessibilityIdentifier(AccessibilityID.shortsCard(video.id))
                    }
                }
                .focusSection()
            }
        }
        .padding(.vertical, 20)
    }

    private static let shortsColumns = 7
}
#endif
