import SmartTubeCore
import SwiftUI

// MARK: - LibraryView
//
// One section of the Library: the sidebar lists each on its own.

struct LibraryView: View {
    let section: LibrarySection
    /// How often the section was picked in the sidebar: each time it loads afresh.
    let picks: Int
    @Environment(AuthService.self) private var auth
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.queueStore) private var queueStore
    @Environment(\.videoPlayer) private var player
    @Environment(\.navigate) private var navigate
    @Environment(SettingsStore.self) private var store
    @State private var model = LazyModel<LibraryViewModel>()
    private var vm: LibraryViewModel { model { LibraryViewModel(api: api, section: section.model) } }
    @State private var scrollStore = ScrollOffsetStore()
    @State private var savedScrollOffset: CGFloat?
    @State private var restoreOffset: CGFloat?
    @State private var queueVideosCount: Int = 0

    enum LibrarySection: String, CaseIterable, Identifiable {
        case subscriptions = "Subs"
        case history = "History"
        case playlists = "Playlists"
        case channels = "Channels"

        var id: String { rawValue }
        /// The sidebar's label; `rawValue` stays the identifier.
        var title: String {
            switch self {
            case .subscriptions: String(localized: "Subscriptions")
            case .history: String(localized: "History")
            case .playlists: String(localized: "Playlists")
            case .channels: String(localized: "Channels")
            }
        }
        var icon: String {
            switch self {
            case .subscriptions: AppSymbol.subscriptions
            case .history: AppSymbol.clock
            case .playlists: AppSymbol.playlistEmpty
            case .channels: AppSymbol.channels
            }
        }
        /// Whole sentences: the section's name can't be put into one in every language.
        var signInPrompt: LocalizedStringKey {
            switch self {
            case .subscriptions: "Sign in to see your subscriptions"
            case .history: "Sign in to see your history"
            case .playlists: "Sign in to see your playlists"
            case .channels: "Sign in to see your channels"
            }
        }
        /// The settings this section's videos follow.
        var feed: FeedFilter.Feed {
            switch self {
            case .subscriptions: return .subscriptions
            case .history: return .history
            case .playlists, .channels: return .playlists
            }
        }
        var model: LibraryViewModel.Section {
            switch self {
            case .subscriptions: return .subscriptions
            case .history: return .history
            case .playlists: return .playlists
            case .channels: return .channels
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Above videos it scrolls with them.
            if section == .playlists, queueVideosCount > 0, !auth.isSignedIn || vm.displayedVideos.isEmpty {
                currentQueueRow
            }
            Group {
                if section == .channels {
                    if vm.channels.isEmpty && vm.isAwaitingContent {
                        PageSpinner()
                    } else if vm.channels.isEmpty {
                        emptyLibraryView
                    } else {
                        ChannelListView(channels: vm.channels) { channel in
                            navigate?(.channel(id: channel.id))
                        }
                    }
                } else if !auth.isSignedIn && section != .subscriptions {
                    segmentSignInPrompt
                } else if vm.isAwaitingContent && vm.displayedVideos.isEmpty {
                    PageSpinner()
                } else if vm.displayedVideos.isEmpty {
                    emptyLibraryView
                } else {
                    let videos = vm.displayedVideos
                    ScrollView {
                        // Writes to ScrollOffsetStore without re-rendering on every scroll tick.
                        ScrollOffsetReader(store: scrollStore)
                            .frame(width: 0, height: 0)

                        if section == .playlists, queueVideosCount > 0 {
                            currentQueueRow
                        }
                        VideoGrid(
                            videos: videos,
                            onSelect: { video in
                                if video.isPlaylist {
                                    navigate?(.playlist(id: video.id, title: video.title))
                                } else {
                                    player?.play(video)
                                }
                            },
                            onNearEnd: { vm.loadMore() }
                        )
                        ScrollOffsetRestorer(targetOffset: restoreOffset) {
                            restoreOffset = nil
                        }
                        .frame(width: 0, height: 0)

                        if vm.isLoading { NextPageSpinner() }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.library(section.rawValue.lowercased()))
        .onChange(of: picks) { vm.reload() }
        .onChange(of: FeedFilter(store.settings, for: section.feed), initial: true) { _, filter in
            vm.filter = filter
        }
        .onChange(of: store.settings.historyState, initial: true) { _, state in
            vm.updateHistoryEnabled(state == .enabled)
        }
        // Signing in or out reloads; the first time, this is the first load.
        .task(id: auth.accessToken) {
            await vm.updateAuthToken(auth.accessToken)
            vm.loadIfNeeded()
        }
        .onChange(of: player?.video) { old, new in
            if old == nil, new != nil {
                savedScrollOffset = scrollStore.scrollView?.contentOffset.y ?? 0
            } else if old != nil, new == nil, let saved = savedScrollOffset {
                restoreOffset = saved
                savedScrollOffset = nil
            }
        }
        .onDisappear {
            // Snapshot while the UIScrollView is still alive and contentOffset accurate.
            if let offset = scrollStore.scrollView?.contentOffset.y, offset > 0 {
                savedScrollOffset = offset
            }
        }
        .onAppear {
            if let saved = savedScrollOffset {
                restoreOffset = saved
                savedScrollOffset = nil
            }
        }
        .task {
            guard section == .playlists else { return }
            queueVideosCount = await queueStore.videos.count
        }
    }

    // A Button, not a tap gesture: tvOS can only focus (and select) buttons.
    @ViewBuilder private var currentQueueRow: some View {
        Button {
            navigate?(.playlist(id: CurrentQueueStore.playlistID, title: "Current Queue"))
        } label: {
            HStack(spacing: 12) {
                Image(systemName: AppSymbol.queue)
                    .font(.title2)
                    .frame(width: 44, height: 44)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Current Queue")
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(.primary)
                    Text("\(queueVideosCount) video\(queueVideosCount == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: AppSymbol.chevronRight)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.card)
        .accessibilityIdentifier("library.currentQueueRow")
        Divider().padding(.horizontal)
    }

    @ViewBuilder private var emptyLibraryView: some View {
        if vm.error != nil {
            LoadFailedView(title: "Couldn't Load Your Library") { vm.reload() }
        } else if !auth.isSignedIn && section == .subscriptions {
            EmptyStateView(symbol: AppSymbol.followChannels, title: "Follow channels to see their latest videos here") {
                Button("Search") {
                    NotificationCenter.default.post(name: .navigateToSearch, object: nil)
                }
                .primaryActionButtonStyle()
            }
        } else {
            EmptyStateView(symbol: AppSymbol.stackLayers, title: "Nothing here yet") {
                Button("Refresh") { vm.reload() }
                    .primaryActionButtonStyle()
                    .accessibilityIdentifier("library.refreshButton")
            }
        }
    }

    private var segmentSignInPrompt: some View {
        EmptyStateView(
            symbol: AppSymbol.personCircleQuestion,
            title: section.signInPrompt
        ) {
            NavigationLink("Sign In", value: AppRoute.signIn)
                .primaryActionButtonStyle()
        }
    }
}
