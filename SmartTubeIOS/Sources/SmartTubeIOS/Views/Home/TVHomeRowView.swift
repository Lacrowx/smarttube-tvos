#if os(tvOS)
import SmartTubeIOSCore
import SwiftUI

// MARK: - TVHomeRowView
//
// One titled row of the tvOS Home screen: a horizontal list of cards and, at the end, a
// See All card. The title is a See All button too (Up from the row reaches it). Each row is
// its own focus section, so Up/Down moves between rows and Left/Right within one. The
// discovery rows (Because You Watched, Recommended for You) are grids of four per line
// instead, so they are browsed with Up/Down only.

struct TVHomeRowView: View {
    let row: HomeRow
    let onSelectVideo: (Video, [Video]) -> Void
    let onSelectPlaylist: (PlaylistInfo) -> Void
    var onSeeAll: (() -> Void)?
    /// Because You Watched: hides this row (long press on one of its cards).
    var onHide: (() -> Void)?

    static let videoCardWidth: CGFloat = 400
    static let shortsCardWidth: CGFloat = 200
    static let horizontalInset: CGFloat = 80
    static let cardSpacing: CGFloat = 40
    static let gridColumns = 4

    private var isGrid: Bool { row.kind == .becauseYouWatched || row.kind == .recommended }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Group {
                if isGrid {
                    grid
                } else {
                    strip
                }
            }
            .environment(
                \.cardMenuAction,
                onHide.map { hide in
                    CardMenuAction(title: "Hide This Row", systemImage: AppSymbol.hideRow, action: hide)
                })
        }
        .focusSection()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.homeRow(row.id))
    }

    private var header: some View {
        TVHomeRowHeader(row: row, onSeeAll: onSeeAll)
    }

    /// Four cards per line. LazyVStack of HStacks rather than LazyVGrid: the focus engine
    /// can't reach LazyVGrid cells that aren't laid out yet (see `VideoGridSection`).
    private var grid: some View {
        LazyVStack(alignment: .leading, spacing: Self.cardSpacing) {
            ForEach(Array(stride(from: 0, to: row.videos.count, by: Self.gridColumns)), id: \.self) { start in
                let line = Array(row.videos[start..<min(start + Self.gridColumns, row.videos.count)])
                // Equatable lines: a new Recommended page redraws only the new lines.
                TVVideoGridLine(
                    videos: line, columnCount: Self.gridColumns, spacing: Self.cardSpacing,
                    onSelect: { [videos = row.videos, onSelectVideo] video in onSelectVideo(video, videos) }
                )
                .equatable()
            }
        }
        .padding(.horizontal, Self.horizontalInset)
        .padding(.vertical, 20)
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: Self.cardSpacing) {
                cards
                if let onSeeAll {
                    TVSeeAllCard(
                        width: row.kind == .shorts ? Self.shortsCardWidth : Self.videoCardWidth, action: onSeeAll)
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
                Button {
                    onSelectVideo(video, row.videos)
                } label: {
                    ShortsCardView(video: video, onTap: { onSelectVideo(video, row.videos) })
                        .frame(width: Self.shortsCardWidth, height: Self.shortsCardWidth * 16 / 9)
                }
                .buttonStyle(.borderless)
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
        VideoCardView(video: video, onSelect: { onSelectVideo(video, row.videos) })
            .accessibilityIdentifier(AccessibilityID.videoCard(video.id))
    }
}

// MARK: - Row header

/// A row's title; with `onSeeAll`, a See All button in a full-width focus section, so Up from
/// any card in the row lands on it.
struct TVHomeRowHeader: View {
    let row: HomeRow
    var onSeeAll: (() -> Void)?

    var body: some View {
        if let onSeeAll {
            HStack {
                Button(action: onSeeAll) {
                    HStack(spacing: 12) {
                        Text(row.title)
                            .lineLimit(1)
                        Image(systemName: AppSymbol.chevronRight)
                            .foregroundStyle(.secondary)
                    }
                    .font(.title3.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier(AccessibilityID.homeRowSeeAll(row.id))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, TVHomeRowView.horizontalInset)
            .focusSection()
        } else {
            Text(row.title)
                .font(.title3.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, TVHomeRowView.horizontalInset)
        }
    }
}

// MARK: - Recommended grid lines

/// Recommended for You as items of Home's own lazy stack (the header, then one item per line
/// of four), not one item holding a nested lazy stack: deep in an endless grid the nested
/// stack made every scroll frame cost more the further down it was.
struct TVHomeGridLines: View {
    let row: HomeRow
    let onSelectVideo: (Video, [Video]) -> Void
    var onSeeAll: (() -> Void)?
    var onNearEnd: (() -> Void)?

    var body: some View {
        TVHomeRowHeader(row: row, onSeeAll: onSeeAll)
        ForEach(Array(stride(from: 0, to: row.videos.count, by: TVHomeRowView.gridColumns)), id: \.self) { start in
            let line = Array(row.videos[start..<min(start + TVHomeRowView.gridColumns, row.videos.count)])
            TVVideoGridLine(
                videos: line, columnCount: TVHomeRowView.gridColumns, spacing: TVHomeRowView.cardSpacing,
                onSelect: { [videos = row.videos, onSelectVideo] video in onSelectVideo(video, videos) }
            )
            .equatable()
            .padding(.horizontal, TVHomeRowView.horizontalInset)
            .focusSection()
            .onAppear {
                // The last two lines ask for more.
                if start >= row.videos.count - 2 * TVHomeRowView.gridColumns { onNearEnd?() }
            }
        }
    }
}

// MARK: - See All card

private struct TVSeeAllCard: View {
    let width: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 12) {
                Image(systemName: AppSymbol.seeAll)
                    .font(.title)
                Text("See All")
                    .font(.headline)
            }
            .frame(width: width * 0.6, height: width * 9 / 16)
        }
        .buttonStyle(.glass)
        .accessibilityIdentifier(AccessibilityID.homeSeeAll)
    }
}

// MARK: - Playlist card

private struct TVPlaylistCard: View {
    let playlist: PlaylistInfo
    let width: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                thumbnail
                    .frame(width: width, height: width * 9 / 16)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .hoverEffect(.highlight)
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
            }
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier(AccessibilityID.playlistCard(playlist.id))
    }

    @ViewBuilder private var thumbnail: some View {
        if let url = playlist.thumbnailURL {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.secondary.opacity(0.2)
            }
        } else {
            ZStack {
                Color.secondary.opacity(0.2)
                Image(systemName: playlist.id == "WL" ? AppSymbol.clock : AppSymbol.stackLayers)
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
#endif
