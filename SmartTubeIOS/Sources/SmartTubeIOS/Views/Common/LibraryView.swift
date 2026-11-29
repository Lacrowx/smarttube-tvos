import SmartTubeIOSCore
import SwiftUI

// MARK: - LibraryView
//
// Shows subscriptions, playlists, watch history and liked videos for the
// signed-in account.  Mirrors the Android launcher activities for
// Subscriptions, Playlists, History and Channels.

public struct LibraryView: View {
    @Environment(AuthService.self) private var auth
    @Environment(BrowseViewModel.self) private var browseVM
    @Environment(\.innerTubeAPI) private var api
    @Environment(SettingsStore.self) private var store
    @State private var selectedSection: LibrarySection = .subscriptions
    @State private var selectedVideo: Video?
    @State private var selectedPlaylist: Video?
    @State private var channelDestination: ChannelDestination?
    @State private var scrollStore = ScrollOffsetStore()
    @State private var savedScrollOffset: CGFloat? = nil
    @State private var restoreOffset: CGFloat? = nil
    @State private var queueVideosCount: Int = 0
    #if os(iOS)
    @Environment(PlayerRouter.self) private var playerRouter
    #endif
    #if os(tvOS)
    @FocusState private var focusedSection: LibrarySection?
    #endif

    enum LibrarySection: String, CaseIterable, Identifiable {
        case subscriptions = "Subs"
        case history = "History"
        case playlists = "Playlists"
        case channels = "Channels"
        case rss = "RSS Feeds"
        case downloads = "Downloads"

        #if os(tvOS)
        // Downloads saves to Photos library — not supported on tvOS. Channels moved here
        // from the Home chips when tvOS Home became rows.
        static var allCases: [LibrarySection] {
            [.subscriptions, .history, .playlists, .channels, .rss]
        }
        #elseif !ENABLE_DOWNLOADS
        // Downloads is compiled out of App Store builds (guideline 5.2.3).
        static var allCases: [LibrarySection] {
            [.subscriptions, .history, .playlists, .rss]
        }
        #else
        static var allCases: [LibrarySection] {
            [.subscriptions, .history, .playlists, .rss, .downloads]
        }
        #endif

        var id: String { rawValue }
        /// The chip's label; `rawValue` stays the identifier ("Subs" fits the iPhone picker).
        var title: String { self == .subscriptions ? "Subscriptions" : rawValue }
        var browseSectionType: BrowseSection.SectionType {
            switch self {
            case .subscriptions: return .subscriptions
            case .history: return .history
            case .playlists: return .playlists
            case .channels: return .channels
            case .rss: return .history  // not used — RSS renders its own view
            case .downloads: return .history  // not used — DownloadsView renders its own content
            }
        }
    }

    /// tvOS: a chip another screen asked to show (Home's See All). Cleared once applied.
    private var requestedSection: Binding<LibrarySection?>?

    public init() {}

    init(requestedSection: Binding<LibrarySection?>) {
        self.requestedSection = requestedSection
    }

    public var body: some View {
        Group {
            libraryContent
        }
        #if os(iOS) || os(tvOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        #if os(tvOS)
        .tvPlayerCover(item: $selectedVideo, api: api)
        #elseif !os(iOS)
        .navigationDestination(item: $selectedVideo) { video in
            PlayerView(video: video, api: api)
        }
        #endif
        .navigationDestination(item: $selectedPlaylist) { stub in
            PlaylistView(playlistId: stub.id, playlistTitle: stub.title, api: api)
        }
        .navigationDestination(item: $channelDestination) { dest in
            ChannelView(channelId: dest.channelId)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openChannel)) { note in
            guard let channelId = note.userInfo?["channelId"] as? String, !channelId.isEmpty else { return }
            channelDestination = ChannelDestination(channelId: channelId)
        }
    }

    private var libraryContent: some View {
        VStack(spacing: 0) {
            #if os(tvOS)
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
            #else
            Picker("Library Section", selection: $selectedSection) {
                ForEach(LibrarySection.allCases) { sec in
                    Text(sec.rawValue).tag(sec)
                        .accessibilityIdentifier("library.picker.\(sec.rawValue.lowercased())")
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("library.sectionPicker")
            .padding()
            #endif

            Group {
                if selectedSection == .rss {
                    RSSFeedsView()
                } else if selectedSection == .channels {
                    if browseVM.subscribedChannels.isEmpty && browseVM.isLoading {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if browseVM.subscribedChannels.isEmpty {
                        emptyLibraryView
                    } else {
                        ChannelListView(channels: browseVM.subscribedChannels) { channel in
                            channelDestination = ChannelDestination(channelId: channel.id)
                        }
                    }
                } else if selectedSection == .downloads {
                    downloadsContent
                } else if !auth.isSignedIn && selectedSection != .subscriptions {
                    segmentSignInPrompt
                } else if browseVM.isLoading && browseVM.videoGroups.flatMap({ $0.videos }).isEmpty {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if browseVM.videoGroups.flatMap({ $0.videos }).isEmpty && !browseVM.isLoading {
                    emptyLibraryView
                } else {
                    let applyHideShorts = store.settings.hideShorts && selectedSection != .history
                    let videos = browseVM.videoGroups.flatMap { $0.videos }
                        .filter { !applyHideShorts || !$0.isShort }
                    ScrollView {
                        // KVO reader — always present; writes to ScrollOffsetStore
                        // without triggering SwiftUI re-renders on every scroll tick.
                        #if os(iOS) || os(tvOS)
                        ScrollOffsetReader(store: scrollStore)
                            .frame(width: 0, height: 0)
                        #endif

                        if browseVM.isLoading && videos.isEmpty {
                            ProgressView().frame(maxWidth: .infinity).padding()
                        }
                        if selectedSection == .playlists, queueVideosCount > 0 {
                            currentQueueRow
                        }
                        VideoGridSection(
                            videos: videos,
                            onSelect: { video in
                                if video.playlistId == video.id {
                                    selectedPlaylist = video
                                } else {
                                    #if os(iOS)
                                    playerRouter.open(video: video, api: api)
                                    #else
                                    selectedVideo = video
                                    #endif
                                }
                            },
                            loadMore: {
                                if let last = videos.last {
                                    browseVM.loadMoreIfNeeded(lastVideo: last)
                                }
                            }
                        )
                        // Offset restorer — always present; no-op when restoreOffset is nil.
                        #if os(iOS) || os(tvOS)
                        ScrollOffsetRestorer(targetOffset: restoreOffset) {
                            restoreOffset = nil
                        }
                        .frame(width: 0, height: 0)
                        #endif

                        if browseVM.isLoading && !videos.isEmpty {
                            ProgressView().frame(maxWidth: .infinity).padding()
                        }
                    }
                    .refreshable { reloadSection() }
                }
            }
            #if os(tvOS)
            // Fill the space below the chips, so a short empty state doesn't pull them down.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            #endif
        }
        .onChange(of: selectedSection) { _, section in
            guard section != .rss && section != .downloads else { return }
            browseVM.select(
                section: BrowseSection(
                    id: section.id,
                    title: section.rawValue,
                    type: section.browseSectionType
                ))
        }
        #if os(tvOS)
        // tvOS: player is opened via navigationDestination(item: $selectedVideo).
        // Save offset when selectedVideo is set; restore when it clears.
        .onChange(of: selectedVideo) { old, new in
            if old == nil, new != nil {
                savedScrollOffset = scrollStore.scrollView?.contentOffset.y ?? 0
            } else if old != nil, new == nil, let saved = savedScrollOffset {
                restoreOffset = saved
                savedScrollOffset = nil
            }
        }
        #endif
        .onDisappear {
            // Snapshot scroll position whenever the Library view leaves the screen
            // (player opening, tab switch, navigation push). At onDisappear time the
            // UIScrollView is still in memory and contentOffset is accurate.
            #if os(iOS) || os(tvOS)
            if let offset = scrollStore.scrollView?.contentOffset.y, offset > 0 {
                savedScrollOffset = offset
            }
            #endif
        }
        .onAppear {
            guard selectedSection != .rss && selectedSection != .downloads else { return }
            browseVM.select(
                section: BrowseSection(
                    id: selectedSection.id,
                    title: selectedSection.rawValue,
                    type: selectedSection.browseSectionType
                ))
            // Restore scroll position when returning from the player, another tab,
            // or any navigation that caused onDisappear to fire.
            #if os(iOS) || os(tvOS)
            if let saved = savedScrollOffset {
                restoreOffset = saved
                savedScrollOffset = nil
            }
            #endif
        }
        .task(id: selectedSection) {
            guard selectedSection == .playlists else { return }
            queueVideosCount = await CurrentQueueStore.shared.videos.count
        }
    }

    // A Button, not a tap gesture: tvOS can only focus (and select) buttons.
    @ViewBuilder private var currentQueueRow: some View {
        Button {
            selectedPlaylist = Video(
                id: CurrentQueueStore.playlistID,
                title: "Current Queue",
                channelTitle: ""
            )
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "list.number")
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
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        #if os(tvOS)
        .buttonStyle(.card)
        #else
        .buttonStyle(.plain)
        #endif
        .accessibilityIdentifier("library.currentQueueRow")
        Divider().padding(.horizontal)
    }

    private func reloadSection() {
        browseVM.loadContent(
            for: BrowseSection(
                id: selectedSection.id,
                title: selectedSection.rawValue,
                type: selectedSection.browseSectionType
            ),
            refresh: true
        )
    }

    @ViewBuilder private var emptyLibraryView: some View {
        if !auth.isSignedIn && selectedSection == .subscriptions {
            EmptyStateView(symbol: "person.badge.plus", title: "Follow channels to see their latest videos here") {
                Button("Search") {
                    NotificationCenter.default.post(name: .navigateToSearch, object: nil)
                }
                .primaryActionButtonStyle()
            }
        } else {
            EmptyStateView(symbol: AppSymbol.stackLayers, title: "Nothing here yet") {
                // Also the way back after a failed load (tvOS has no pull-to-refresh).
                Button("Refresh") { reloadSection() }
                    .primaryActionButtonStyle()
                    .accessibilityIdentifier("library.refreshButton")
            }
        }
    }

    private var segmentSignInPrompt: some View {
        EmptyStateView(
            symbol: AppSymbol.personCircleQuestion,
            title: "Sign in to see your \(selectedSection.title.lowercased())"
        ) {
            NavigationLink("Sign In") {
                SignInView()
            }
            .primaryActionButtonStyle()
        }
    }
}

extension LibraryView {
    @ViewBuilder fileprivate var downloadsContent: some View {
        #if ENABLE_DOWNLOADS
        DownloadsView()
            .environment(DownloadStore.shared)
        #endif
    }
}
