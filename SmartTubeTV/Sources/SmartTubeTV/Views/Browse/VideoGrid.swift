import SmartTubeCore
import SwiftUI

// MARK: - VideoGrid
//
// The one grid of video cards: lines of cards in a lazy stack (`LazyVGrid` hides its first
// line from the tvOS focus engine). `VideoGridLines` are the lines alone, for a screen that puts
// them into its own lazy stack (Home, Channel): a nested lazy stack made every scroll frame cost
// more the further down an endless grid it was.
//
// Each line is equatable on its videos, so a new page redraws only the lines it changed. Their
// actions go through `VideoGridActions`, a reference that always holds the newest closures,
// so a line skipped as unchanged doesn't call an old one. Paging: see `VideoPaging.isNearEnd`.

/// What a grid's cards look like.
enum VideoCardKind: Equatable {
    /// Landscape video cards filling the width, four to a line. `playlistId` is the playlist
    /// the grid shows, for the cards' Remove and Move actions.
    case video(playlistId: String? = nil)
    /// Portrait Shorts cards, seven to a line.
    case shorts

    var columns: Int {
        switch self {
        case .video: return 4
        case .shorts: return 7
        }
    }
}

struct VideoGrid: View {
    let videos: [Video]
    var kind: VideoCardKind = .video()
    let onSelect: (Video) -> Void
    var onNearEnd: (() -> Void)?

    @Environment(SettingsStore.self) private var store

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            VideoGridLines(
                videos: videos, kind: kind, compact: store.settings.compactThumbnails, onSelect: onSelect,
                onNearEnd: onNearEnd)
        }
        .padding(.vertical, 8)
        .focusSection()
    }
}

/// The grid's lines, without a stack of their own. `lineSpacing` goes below each line (a stack
/// with spacing of its own passes 0), `horizontalPadding` on both sides of it (`nil`: the
/// system's padding).
struct VideoGridLines: View {
    let videos: [Video]
    var kind: VideoCardKind = .video()
    /// Cards on a line; `nil`: the kind's own number.
    var columns: Int?
    /// Settings › Compact Thumbnails: a list of small video cards, one to a line.
    var compact = false
    var lineSpacing: CGFloat = videoGridRowSpacing
    var horizontalPadding: CGFloat? = 0
    let onSelect: (Video) -> Void
    var onNearEnd: (() -> Void)?

    @Environment(SettingsStore.self) private var store
    @State private var actions = VideoGridActions()

    var body: some View {
        let compact = compact && kind != .shorts
        let thumbnails = ThumbnailOptions(store.settings)
        let columns = compact ? 1 : columns ?? kind.columns
        actions.update(onSelect: onSelect, onNearEnd: onNearEnd)
        return ForEach(Array(stride(from: 0, to: videos.count, by: columns)), id: \.self) { start in
            VideoGridLine(
                videos: Array(videos[start..<min(start + columns, videos.count)]),
                kind: kind, compact: compact, thumbnails: thumbnails, columns: columns,
                spacing: compact ? 0 : lineSpacing,
                horizontalPadding: horizontalPadding,
                isNearEnd: VideoPaging.isNearEnd(lineStart: start, itemCount: videos.count, columns: columns),
                actions: actions
            )
            .equatable()
        }
    }
}

/// The closures of a grid, by reference (see the file comment).
@MainActor
final class VideoGridActions {
    private(set) var onSelect: (Video) -> Void = { _ in }
    private(set) var onNearEnd: (() -> Void)?

    func update(onSelect: @escaping (Video) -> Void, onNearEnd: (() -> Void)?) {
        self.onSelect = onSelect
        self.onNearEnd = onNearEnd
    }
}

// MARK: - Line

private struct VideoGridLine: View, Equatable {
    let videos: [Video]
    let kind: VideoCardKind
    let compact: Bool
    let thumbnails: ThumbnailOptions
    let columns: Int
    let spacing: CGFloat
    let horizontalPadding: CGFloat?
    let isNearEnd: Bool
    let actions: VideoGridActions

    /// A card's width with three to a line, for its thumbnail.
    private static let wideCardWidth: CGFloat = 560

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.videos == rhs.videos && lhs.kind == rhs.kind && lhs.compact == rhs.compact
            && lhs.thumbnails == rhs.thumbnails
            && lhs.columns == rhs.columns && lhs.spacing == rhs.spacing
            && lhs.horizontalPadding == rhs.horizontalPadding && lhs.isNearEnd == rhs.isNearEnd
    }

    /// Changes when the line should look at paging again: it appeared (`.task`), a page
    /// filled it up while it shows, or it became one of the last lines.
    private struct PagingTrigger: Equatable {
        let count: Int
        let isNearEnd: Bool
    }

    var body: some View {
        content
            .padding(.horizontal, horizontalPadding)
            .padding(.bottom, spacing)
            .focusSection()
            .task(id: PagingTrigger(count: videos.count, isNearEnd: isNearEnd)) {
                if isNearEnd { actions.onNearEnd?() }
            }
    }

    @ViewBuilder private var content: some View {
        if compact {
            VStack(spacing: 0) {
                ForEach(videos, id: \.gridID) { video in
                    VideoCardView(
                        video: video, compact: true, currentPlaylistId: playlistId, thumbnails: thumbnails,
                        onSelect: { actions.onSelect(video) }
                    )
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    .accessibilityIdentifier(AccessibilityID.videoCard(video.id))
                    Divider().padding(.horizontal)
                }
            }
        } else if kind == .shorts {
            HStack(alignment: .top, spacing: TVHomeRowView.cardSpacing) {
                ForEach(videos, id: \.gridID) { video in
                    ShortsCardView(video: video, deArrow: thumbnails.deArrow, onTap: { actions.onSelect(video) })
                        .frame(width: TVHomeRowView.shortsCardWidth)
                        .accessibilityIdentifier(AccessibilityID.shortsCard(video.id))
                }
            }
        } else {
            HStack(alignment: .top, spacing: videoGridRowSpacing) {
                ForEach(videos, id: \.gridID) { video in
                    VideoCardView(
                        video: video, compact: false, currentPlaylistId: playlistId, thumbnails: thumbnails,
                        width: columns < kind.columns ? Self.wideCardWidth : VideoCardView.standardWidth,
                        onSelect: { actions.onSelect(video) }
                    )
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier(AccessibilityID.videoCard(video.id))
                }
                // A short last line keeps the other lines' card width.
                ForEach(0..<max(columns - videos.count, 0), id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                }
            }
        }
    }

    private var playlistId: String? {
        if case .video(let playlistId) = kind { return playlistId }
        return nil
    }
}

extension Video {
    /// A playlist can hold a video twice: its position tells the two entries apart.
    var gridID: String { "\(playlistIndex ?? -1)-\(id)" }
}
