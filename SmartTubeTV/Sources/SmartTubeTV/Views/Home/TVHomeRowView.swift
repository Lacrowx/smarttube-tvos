import SmartTubeCore
import SwiftUI

// MARK: - TVHomeRowView
//
// One titled row of the tvOS Home screen: a horizontal list of cards and, at its end or start, a
// See All card. Titles don't take focus, so Down goes from one row's cards straight to the
// next row's. Each row is its own focus section, so Up/Down moves between rows and
// Left/Right within one. As the last row, Recommended for You is a grid: `TVHomeGridLines`.

///
/// Equatable on its row and settings: Home recomposes its feed when one row changes, and the
/// other rows skip their body. The actions (See All too) are the same for every update of a row.
struct TVHomeRowView: View, Equatable {
    let row: HomeRow
    var thumbnails = ThumbnailOptions()
    var cardSize = HomeCardSize.medium
    var seeAllPosition = HomeSeeAllPosition.end
    /// Recommended for You: the age filter beside its title.
    var age: Binding<RecommendedAge>?
    let onSelectVideo: (Video) -> Void
    let onSelectPlaylist: (PlaylistInfo) -> Void
    var onSeeAll: (() -> Void)?
    /// The age filter leaves nothing of what has loaded: fetches more.
    var onEmpty: (() -> Void)?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.thumbnails == rhs.thumbnails && lhs.cardSize == rhs.cardSize
            && lhs.seeAllPosition == rhs.seeAllPosition && lhs.age?.wrappedValue == rhs.age?.wrappedValue
    }

    /// Recommended for You and topics go on without end: the rest is on their See All page.
    private static let maxVideos = 20
    static let horizontalInset: CGFloat = 80

    @Environment(\.cardDensity) private var density
    private var videoWidth: CGFloat { cardSize.videoWidth * density.scale }
    private var shortsWidth: CGFloat { cardSize.shortsWidth * density.scale }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TVHomeRowHeader(source: row.source, age: age)
            if row.videos.isEmpty, row.playlists.isEmpty {
                TVHomeNothingRecent(onAppear: onEmpty)
            } else {
                strip
            }
        }
        .focusSection()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.homeRow(row.id))
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: density.spacing) {
                // Outside the lazy stack, which takes its height from its first card: See All has no
                // text under it, and the videos' thumbnails shrank to fit.
                if seeAllPosition == .start { seeAllCard }
                LazyHStack(alignment: .top, spacing: density.spacing) {
                    cards
                    if seeAllPosition == .end { seeAllCard }
                }
            }
            .padding(.horizontal, Self.horizontalInset)
            .padding(.vertical, 20)
        }
        // Focused cards lift past the row's bounds.
        .scrollClipDisabled()
    }

    @ViewBuilder private var seeAllCard: some View {
        if let onSeeAll {
            TVSeeAllCard(isPortrait: row.kind == .shorts, action: onSeeAll)
                .frame(width: row.kind == .shorts ? shortsWidth : videoWidth)
                .accessibilityIdentifier(AccessibilityID.homeRowSeeAll(row.id))
        }
    }

    private var videos: some Collection<Video> {
        let goesOn: Bool
        if case .topic = row.source { goesOn = true } else { goesOn = row.kind == .recommended }
        return row.videos.prefix(goesOn ? Self.maxVideos : row.videos.count)
    }

    @ViewBuilder private var cards: some View {
        switch row.kind {
        case .playlists:
            ForEach(row.playlists) { playlist in
                TVPlaylistCard(playlist: playlist, width: videoWidth) { onSelectPlaylist(playlist) }
            }
        case .shorts:
            ForEach(row.videos) { video in
                ShortsCardView(video: video, deArrow: thumbnails.deArrow, onTap: { onSelectVideo(video) })
                    .frame(width: shortsWidth)
                    .accessibilityIdentifier(AccessibilityID.shortsCard(video.id))
            }
        default:
            ForEach(Array(videos)) { video in
                videoCard(video)
                    .frame(width: videoWidth)
            }
        }
    }

    private func videoCard(_ video: Video) -> some View {
        VideoCardView(
            video: video, thumbnails: thumbnails, width: videoWidth, onSelect: { onSelectVideo(video) }
        )
        .accessibilityIdentifier(AccessibilityID.videoCard(video.id))
    }
}

// MARK: - Row header

/// A row's title, and for Recommended for You its age filter. The title isn't focusable: See All is a
/// card of the row.
struct TVHomeRowHeader: View {
    let source: HomeRowSource
    var age: Binding<RecommendedAge>?
    @Environment(SettingsStore.self) private var store
    @Environment(\.cardDensity) private var density

    var body: some View {
        if let age {
            HStack(spacing: 32) {
                title
                ageMenu(age)
            }
            // Full width, so Up and Down reach the button from every column.
            .frame(maxWidth: .infinity, alignment: .leading)
            .focusSection()
        } else {
            title
        }
    }

    private var title: some View {
        store.settings.tvHomeLayout.title(of: source)
            .font(density.rowTitleFont)
            .lineLimit(1)
            .padding(.leading, TVHomeRowView.horizontalInset)
            .accessibilityAddTraits(.isHeader)
    }

    private func ageMenu(_ age: Binding<RecommendedAge>) -> some View {
        Menu {
            Picker("Show Videos From", selection: age) {
                ForEach(RecommendedAge.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Label(age.wrappedValue.title, systemImage: AppSymbol.filter)
                .accessibilityIdentifier(AccessibilityID.homeRecommendedAge)
        }
        .buttonStyle(.glass)
    }
}

/// Recommended for You when its age filter leaves nothing of what has loaded.
struct TVHomeNothingRecent: View {
    let onAppear: (() -> Void)?

    var body: some View {
        Text("No recommendations this recent yet.")
            .foregroundStyle(.secondary)
            .padding(.horizontal, TVHomeRowView.horizontalInset)
            .onAppear { onAppear?() }
    }
}

// MARK: - Recommended grid lines

/// Recommended for You as items of Home's own lazy stack (the header, then one item per line),
/// not one item holding a nested lazy stack: deep in an endless grid the nested stack made every
/// scroll frame cost more the further down it was.
struct TVHomeGridLines: View {
    let row: HomeRow
    let columns: Int
    @Binding var age: RecommendedAge
    let onSelectVideo: (Video) -> Void
    var onNearEnd: (() -> Void)?
    var onHeaderFocus: (() -> Void)?

    var body: some View {
        TVHomeRowHeader(source: row.source, age: $age)
            .onFocusEnter(onHeaderFocus)
        if row.videos.isEmpty {
            TVHomeNothingRecent(onAppear: onNearEnd)
        }
        VideoGridLines(
            videos: row.videos, columns: columns, lineSpacing: 0,
            horizontalPadding: TVHomeRowView.horizontalInset, onSelect: onSelectVideo,
            onNearEnd: onNearEnd)
    }
}

// MARK: - See All card

/// The last card of a row: a thumbnail-sized tile that lifts like the video cards.
struct TVSeeAllCard: View {
    /// Shorts rows: a 9:16 tile.
    var isPortrait = false
    let action: () -> Void
    @Environment(\.cardDensity) private var density

    var body: some View {
        Button(action: action) {
            ArtworkPlaceholder()
                .aspectRatio(isPortrait ? 9 / 16 : 16 / 9, contentMode: .fit)
                .clipShape(.rect(cornerRadius: TVCornerRadius.thumbnail))
                .overlay {
                    VStack(spacing: 12 * density.scale) {
                        Image(systemName: AppSymbol.seeAll)
                            .font(density == .compact ? .headline : .title)
                        Text("See All")
                            .font(density == .compact ? density.titleFont : .headline)
                    }
                    .foregroundStyle(.secondary)
                }
                .focusedCardLift()
        }
        .buttonStyle(.borderless)
        .returnsFocusFromSidebar()
    }
}

// MARK: - Playlist card

struct TVPlaylistCard: View {
    let playlist: PlaylistInfo
    let width: CGFloat
    let action: () -> Void
    @Environment(\.cardDensity) private var density

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                thumbnail
                    .frame(width: width, height: width * 9 / 16)
                    .clipShape(.rect(cornerRadius: TVCornerRadius.thumbnail))
                    .focusedCardLift()
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.title)
                        .font(density.titleFont)
                        .lineLimit(1)
                    if let count = playlist.videoCount {
                        Text("\(count) videos")
                            .font(density.detailFont)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: width, alignment: .leading)
                .clearsFocusedCardLift()
            }
        }
        .buttonStyle(.borderless)
        .returnsFocusFromSidebar()
        .accessibilityIdentifier(AccessibilityID.playlistCard(playlist.id))
    }

    @ViewBuilder private var thumbnail: some View {
        if let url = playlist.thumbnailURL {
            ThumbnailImage(urls: [url], maxPointSize: width * 1.2) { _ in
                ArtworkPlaceholder()
            }
        } else {
            ArtworkPlaceholder(
                symbol: playlist.id == PlaylistInfo.watchLaterID ? AppSymbol.clock : AppSymbol.stackLayers)
        }
    }
}
