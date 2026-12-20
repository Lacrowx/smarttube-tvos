import SmartTubeCore
import SwiftUI

// MARK: - TVHomeRowView
//
// One titled row of the tvOS Home screen: a horizontal list of cards and, at the end, a
// See All card. Titles don't take focus, so Down goes from one row's cards straight to the
// next row's. Each row is its own focus section, so Up/Down moves between rows and
// Left/Right within one. Recommended for You is a grid instead: `TVHomeGridLines`.

///
/// Equatable on its row and settings: Home recomposes its feed when one row changes, and the
/// other rows skip their body. The actions (See All too) are the same for every update of a row.
struct TVHomeRowView: View, Equatable {
    let row: HomeRow
    var thumbnails = ThumbnailOptions()
    let onSelectVideo: (Video) -> Void
    let onSelectPlaylist: (PlaylistInfo) -> Void
    var onSeeAll: (() -> Void)?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.thumbnails == rhs.thumbnails
    }

    static let videoCardWidth: CGFloat = 400
    static let shortsCardWidth: CGFloat = 200
    static let horizontalInset: CGFloat = 80
    static let cardSpacing: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            strip
        }
        .focusSection()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.homeRow(row.id))
    }

    private var header: some View {
        TVHomeRowHeader(title: row.title)
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: Self.cardSpacing) {
                cards
                if let onSeeAll {
                    TVSeeAllCard(isPortrait: row.kind == .shorts, action: onSeeAll)
                        .frame(width: row.kind == .shorts ? Self.shortsCardWidth : Self.videoCardWidth)
                        .accessibilityIdentifier(AccessibilityID.homeRowSeeAll(row.id))
                }
            }
            .padding(.horizontal, Self.horizontalInset)
            .padding(.vertical, 20)
        }
        // Focused cards lift past the row's bounds.
        .scrollClipDisabled()
    }

    @ViewBuilder private var cards: some View {
        switch row.kind {
        case .playlists:
            ForEach(row.playlists) { playlist in
                TVPlaylistCard(playlist: playlist, width: Self.videoCardWidth) { onSelectPlaylist(playlist) }
            }
        case .shorts:
            ForEach(row.videos) { video in
                ShortsCardView(video: video, deArrow: thumbnails.deArrow, onTap: { onSelectVideo(video) })
                    .frame(width: Self.shortsCardWidth)
                    .accessibilityIdentifier(AccessibilityID.shortsCard(video.id))
            }
        default:
            ForEach(row.videos) { video in
                videoCard(video)
                    .frame(width: Self.videoCardWidth)
            }
        }
    }

    private func videoCard(_ video: Video) -> some View {
        VideoCardView(video: video, thumbnails: thumbnails, onSelect: { onSelectVideo(video) })
            .accessibilityIdentifier(AccessibilityID.videoCard(video.id))
    }
}

// MARK: - Row header

/// A row's title. Not focusable: See All is the card at the end of the row.
struct TVHomeRowHeader: View {
    let title: String

    var body: some View {
        Text(LocalizedStringKey(title))
            .font(.title3.weight(.semibold))
            .lineLimit(1)
            .padding(.leading, TVHomeRowView.horizontalInset)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Recommended grid lines

/// Recommended for You as items of Home's own lazy stack (the header, then one item per line
/// of four), not one item holding a nested lazy stack: deep in an endless grid the nested
/// stack made every scroll frame cost more the further down it was.
struct TVHomeGridLines: View {
    let row: HomeRow
    @Binding var age: RecommendedAge
    let onSelectVideo: (Video) -> Void
    var onNearEnd: (() -> Void)?
    var onHeaderFocus: (() -> Void)?

    var body: some View {
        HStack(spacing: 32) {
            TVHomeRowHeader(title: row.title)
            ageMenu
        }
        // Full width, so Up and Down reach the button from every column.
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
        .onFocusEnter(onHeaderFocus)
        if row.videos.isEmpty {
            Text("No recommendations this recent yet.")
                .foregroundStyle(.secondary)
                .padding(.horizontal, TVHomeRowView.horizontalInset)
                .onAppear { onNearEnd?() }
        }
        VideoGridLines(
            videos: row.videos, lineSpacing: 0, horizontalPadding: TVHomeRowView.horizontalInset,
            onSelect: onSelectVideo,
            onNearEnd: onNearEnd)
    }

    private var ageMenu: some View {
        Menu {
            Picker("Show Videos From", selection: $age) {
                ForEach(RecommendedAge.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Label(age.title, systemImage: AppSymbol.filter)
                .accessibilityIdentifier(AccessibilityID.homeRecommendedAge)
        }
        .buttonStyle(.glass)
    }
}

// MARK: - See All card

/// The last card of a row: a thumbnail-sized tile that lifts like the video cards.
struct TVSeeAllCard: View {
    /// Shorts rows: a 9:16 tile.
    var isPortrait = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ArtworkPlaceholder()
                .aspectRatio(isPortrait ? 9 / 16 : 16 / 9, contentMode: .fit)
                .clipShape(.rect(cornerRadius: TVCornerRadius.thumbnail))
                .overlay {
                    VStack(spacing: 12) {
                        Image(systemName: AppSymbol.seeAll)
                            .font(.title)
                        Text("See All")
                            .font(.headline)
                    }
                    .foregroundStyle(.secondary)
                }
                .focusedCardLift()
        }
        .buttonStyle(.borderless)
    }
}

// MARK: - Playlist card

struct TVPlaylistCard: View {
    let playlist: PlaylistInfo
    let width: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                thumbnail
                    .frame(width: width, height: width * 9 / 16)
                    .clipShape(.rect(cornerRadius: TVCornerRadius.thumbnail))
                    .focusedCardLift()
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    if let count = playlist.videoCount {
                        Text("\(count) videos")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: width, alignment: .leading)
                .clearsFocusedCardLift()
            }
        }
        .buttonStyle(.borderless)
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
