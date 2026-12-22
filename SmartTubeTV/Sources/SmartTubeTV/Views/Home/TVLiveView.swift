import SmartTubeCore
import SwiftUI

// MARK: - TVLiveView
//
// The sidebar's Live page: a row of streams for each `LiveShelf`, laid out like Home's rows.

struct TVLiveView: View {
    /// How often Live was picked in the sidebar: each time it loads afresh.
    let picks: Int
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.cardDensity) private var density
    @State private var model = LazyModel<LiveViewModel>()
    private var vm: LiveViewModel { model { LiveViewModel(api: api) } }

    var body: some View {
        let shelves = vm.displayedShelves
        ScrollView {
            LazyVStack(alignment: .leading, spacing: density.spacing) {
                ForEach(shelves) { TVLiveRow(shelf: $0) }
            }
            .padding(.top, TVHomeView.sidebarLabelClearance)
            .padding(.bottom, 60)
        }
        .ignoresSafeArea(edges: [.horizontal, .top])
        .overlay {
            if shelves.isEmpty { emptyState }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.live)
        .onChange(of: picks) { vm.load() }
        .onChange(of: FeedFilter(store.settings, for: .live), initial: true) { _, filter in vm.filter = filter }
        .task(id: auth.accessToken) { await vm.updateAuthToken(auth.tokenForFeeds()) }
        .onAppear { vm.refreshIfStale() }
    }

    @ViewBuilder private var emptyState: some View {
        if vm.isAwaitingContent {
            PageSpinner()
        } else if vm.error != nil {
            LoadFailedView(title: "Couldn't Load Live Streams") { vm.load() }
        } else {
            EmptyStateView(symbol: AppSymbol.live, title: "No Live Streams Right Now") {
                Button("Refresh") { vm.load() }
                    .primaryActionButtonStyle()
                    .accessibilityIdentifier(AccessibilityID.liveEmpty)
            }
        }
    }
}

// MARK: - Row

private struct TVLiveRow: View {
    let shelf: LiveShelf
    @Environment(SettingsStore.self) private var store
    @Environment(\.cardDensity) private var density
    @Environment(\.videoPlayer) private var player

    var body: some View {
        let width = store.settings.tvHomeCardSize.videoWidth * density.scale
        VStack(alignment: .leading, spacing: 16) {
            Text(shelf.kind.title)
                .font(density.rowTitleFont)
                .padding(.leading, TVHomeRowView.horizontalInset)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: density.spacing) {
                    ForEach(shelf.videos) { video in
                        VideoCardView(
                            video: video, thumbnails: ThumbnailOptions(store.settings), width: width,
                            onSelect: { player?.play(video) }
                        )
                        .frame(width: width)
                        .accessibilityIdentifier(AccessibilityID.videoCard(video.id))
                    }
                }
                .padding(.horizontal, TVHomeRowView.horizontalInset)
                .padding(.vertical, 20)
            }
            // Focused cards lift past the row's bounds.
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

extension LiveShelf.Kind {
    fileprivate var title: LocalizedStringResource {
        switch self {
        case .subscriptions: return "Subscriptions"
        case .liveNow: return "Live Now"
        case .news: return "News"
        case .gaming: return "Gaming"
        case .sports: return "Sports"
        }
    }
}
