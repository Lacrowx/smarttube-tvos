import SmartTubeCore
import SwiftUI

// MARK: - LibraryView
//
// Mirrors the Android launcher activities.

public struct LibraryView: View {
    @Environment(AuthService.self) private var auth
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.videoPlayer) private var player
    @Environment(\.navigate) private var navigate
    @Environment(SettingsStore.self) private var store
    @State private var selectedSection: LibrarySection = .subscriptions
    @State private var model = LazyModel<LibraryViewModel>()
    private var vm: LibraryViewModel { model { LibraryViewModel(api: api, section: selectedSection.model) } }
    @State private var scrollStore = ScrollOffsetStore()
    @State private var savedScrollOffset: CGFloat?
    @State private var restoreOffset: CGFloat?
    @State private var queueVideosCount: Int = 0
    @FocusState private var focusedSection: LibrarySection?

    enum LibrarySection: String, CaseIterable, Identifiable {
        case subscriptions = "Subs"
        case history = "History"
        case playlists = "Playlists"
        case channels = "Channels"

        var id: String { rawValue }
        /// The chip's label; `rawValue` stays the identifier.
        var title: String {
            switch self {
            case .subscriptions: String(localized: "Subscriptions")
            case .history: String(localized: "History")
            case .playlists: String(localized: "Playlists")
            case .channels: String(localized: "Channels")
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

    /// A chip another screen asked to show (Home's See All). Cleared once applied.
    private var requestedSection: Binding<LibrarySection?>?

    public init() {}

    init(requestedSection: Binding<LibrarySection?>) {
        self.requestedSection = requestedSection
    }

    public var body: some View {
        Group {
            libraryContent
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var libraryContent: some View {
        VStack(spacing: 0) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(LibrarySection.allCases) { sec in
                        let isSelected = selectedSection == sec
                        Button {
                            // Pressing the selected chip again reloads it.
                            if selectedSection == sec {
                                reloadSection()
                            } else {
                                selectedSection = sec
                            }
                        } label: {
                            Text(sec.title)
                                .font(.headline)
                        }
                        .buttonStyle(.tvChip(isSelected: isSelected))
                        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                        .accessibilityIdentifier("library.chip.\(sec.rawValue.lowercased())")
                        .focused($focusedSection, equals: sec)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .focusSection()
            // `.userInitiated`: also when focus comes down from the tab bar, not only on first appear.
            .defaultFocus($focusedSection, selectedSection, priority: .userInitiated)
            .onChange(of: requestedSection?.wrappedValue, initial: true) { _, requested in
                guard let requested else { return }
                selectedSection = requested
                requestedSection?.wrappedValue = nil
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("library.chipBar")

            Group {
                if selectedSection == .channels {
                    if vm.channels.isEmpty && vm.isAwaitingContent {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if vm.channels.isEmpty {
                        emptyLibraryView
                    } else {
                        ChannelListView(channels: vm.channels) { channel in
                            navigate?(.channel(id: channel.id))
                        }
                    }
                } else if !auth.isSignedIn && selectedSection != .subscriptions {
                    segmentSignInPrompt
                } else if vm.isAwaitingContent && vm.displayedVideos.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if vm.displayedVideos.isEmpty {
                    emptyLibraryView
                } else {
                    let videos = vm.displayedVideos
                    ScrollView {
                        // Writes to ScrollOffsetStore without re-rendering on every scroll tick.
                        ScrollOffsetReader(store: scrollStore)
                            .frame(width: 0, height: 0)

                        if vm.isLoading && videos.isEmpty {
                            ProgressView().frame(maxWidth: .infinity).padding()
                        }
                        if selectedSection == .playlists, queueVideosCount > 0 {
                            currentQueueRow
                        }
                        VideoGrid(
                            videos: videos,
                            onSelect: { video in
                                if video.playlistId == video.id {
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

                        if vm.isLoading && !videos.isEmpty {
                            ProgressView().frame(maxWidth: .infinity).padding()
                        }
                    }
                }
            }
            // Fill the space below the chips, so a short empty state doesn't pull them down.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: selectedSection) { _, section in vm.select(section.model) }
        .onChange(of: FeedFilter(store.settings, for: selectedSection.feed), initial: true) { _, filter in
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
        .task(id: selectedSection) {
            guard selectedSection == .playlists else { return }
            queueVideosCount = await CurrentQueueStore.shared.videos.count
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

    private func reloadSection() {
        vm.reload()
    }

    @ViewBuilder private var emptyLibraryView: some View {
        if vm.error != nil {
            ContentUnavailableView {
                Label("Couldn't Load Your Library", systemImage: AppSymbol.warning)
            } description: {
                Text("Check your connection and try again.")
            } actions: {
                Button("Try Again") { reloadSection() }
                    .primaryActionButtonStyle()
            }
        } else if !auth.isSignedIn && selectedSection == .subscriptions {
            EmptyStateView(symbol: AppSymbol.followChannels, title: "Follow channels to see their latest videos here") {
                Button("Search") {
                    NotificationCenter.default.post(name: .navigateToSearch, object: nil)
                }
                .primaryActionButtonStyle()
            }
        } else {
            EmptyStateView(symbol: AppSymbol.stackLayers, title: "Nothing here yet") {
                Button("Refresh") { reloadSection() }
                    .primaryActionButtonStyle()
                    .accessibilityIdentifier("library.refreshButton")
            }
        }
    }

    private var segmentSignInPrompt: some View {
        EmptyStateView(
            symbol: AppSymbol.personCircleQuestion,
            title: selectedSection.signInPrompt
        ) {
            NavigationLink("Sign In", value: AppRoute.signIn)
                .primaryActionButtonStyle()
        }
    }
}
