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
    @Environment(AIChannelStore.self) private var aiChannels
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.cardSize) private var cardSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = LazyModel<LiveViewModel>()
    private var vm: LiveViewModel { model { LiveViewModel(api: api, region: region) } }
    private var region: String { LiveRegion.code(chosen: store.settings.tvLiveRegion) }

    /// Until the first streams are in, the region's button would take the focus the first card should get.
    @State private var hasLoaded = false
    @FocusState private var isInRows: Bool

    /// The sidebar's label and the region's button share a line.
    private static let buttonLineTop: CGFloat = 46

    var body: some View {
        let shelves = vm.displayedShelves
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                regionMenu
                    .disabled(!hasLoaded)
                    .padding(.top, Self.buttonLineTop)
                    .frame(height: TVHomeView.sidebarLabelClearance, alignment: .top)
                LazyVStack(alignment: .leading, spacing: cardSize.spacing) {
                    ForEach(shelves) { TVLiveRow(shelf: $0) }
                }
                .focused($isInRows)
            }
            .padding(.bottom, 60)
        }
        .defaultFocus($isInRows, true, priority: .userInitiated)
        .ignoresSafeArea(edges: [.horizontal, .top])
        .overlay {
            if shelves.isEmpty { emptyState }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.live)
        .onChange(of: vm.isAwaitingContent, initial: true) { _, isAwaiting in
            if !isAwaiting { hasLoaded = true }
        }
        .onChange(of: picks) { vm.load() }
        .onChange(
            of: FeedFilter(store.settings, for: .live, aiChannels: aiChannels.matches), initial: true
        ) { _, filter in
            vm.filter = filter
        }
        .onChange(of: region) { _, region in vm.region = region }
        .task(id: auth.accessToken) { await vm.updateAuthToken(auth.tokenForFeeds()) }
        .onAppear { vm.refreshIfStale() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { vm.refreshIfStale() }
        }
    }

    private var regionMenu: some View {
        Menu {
            Picker("Live Streams From", selection: Bindable(store).settings.tvLiveRegion) {
                ForEach(LiveRegion.options, id: \.self) { option in
                    Text(verbatim: LiveRegion.optionName(option)).tag(option)  // verbatim: localized already
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label {
                Text(verbatim: LiveRegion.name(region))  // verbatim: localized already
            } icon: {
                Image(systemName: AppSymbol.region)
            }
            .accessibilityIdentifier(AccessibilityID.liveRegion)
        }
        .buttonStyle(.glass)
        .padding(.trailing, TVHomeRowView.horizontalInset)
        // Full width, so Up reaches the button from every column.
        .frame(maxWidth: .infinity, alignment: .trailing)
        .focusSection()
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
    @Environment(\.cardSize) private var cardSize
    @Environment(\.videoPlayer) private var player

    var body: some View {
        let width = cardSize.videoWidth
        VStack(alignment: .leading, spacing: 16) {
            Text(shelf.kind.title)
                .font(cardSize.rowTitleFont)
                .padding(.leading, TVHomeRowView.horizontalInset)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: cardSize.spacing) {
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

extension LiveRegion {
    /// nil, the Apple TV's own region, then every country by name.
    static let options: [String?] =
        [nil] + codes.sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }

    static func name(_ code: String) -> String {
        Locale.appLanguage.localizedString(forRegionCode: code) ?? code
    }

    static func optionName(_ option: String?) -> String {
        option.map(name) ?? String(localized: "Apple TV's Region (\(name(code(chosen: nil))))")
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
