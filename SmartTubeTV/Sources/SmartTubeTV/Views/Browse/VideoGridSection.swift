import SmartTubeCore
import SwiftUI

// MARK: - TVVideoGridLine

/// One line of four cards in a tvOS grid. Compared by its videos only (`onSelect` is the same
/// action for every line), so lines whose videos didn't change skip their body.
struct TVVideoGridLine: View, Equatable {
    let videos: [Video]
    let columnCount: Int
    var spacing: CGFloat = videoGridRowSpacing
    let onSelect: (Video) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.videos == rhs.videos && lhs.columnCount == rhs.columnCount && lhs.spacing == rhs.spacing
    }

    var body: some View {
        HStack(alignment: .top, spacing: spacing) {
            ForEach(videos) { video in
                VideoCardView(video: video, compact: false, onSelect: { onSelect(video) })
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("video.card.\(video.id)")
            }
            ForEach(0..<max(columnCount - videos.count, 0), id: \.self) { _ in
                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
            }
        }
    }
}

// MARK: - VideoGridSection

struct VideoGridSection: View {
    let videos: [Video]
    let onSelect: (Video) -> Void
    var loadMore: (() -> Void)? = nil

    @Environment(SettingsStore.self) private var store

    var body: some View {
        let compact = store.settings.compactThumbnails
        if compact {
            LazyVStack(spacing: 0) {
                ForEach(videos) { video in
                    VideoCardView(video: video, compact: true, onSelect: { onSelect(video) })
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                        .accessibilityIdentifier("video.card.\(video.id)")
                        .onAppear {
                            if video.id == videos.last?.id { loadMore?() }
                        }
                    Divider().padding(.horizontal)
                }
            }
            .focusSection()
        } else {
            // LazyVGrid on tvOS causes the first row of grid items to appear
            // invisible — the focus engine cannot traverse cells that have not
            // been laid out yet. Use LazyVStack + HStack rows (4 per row) instead.
            let columnCount = 4
            LazyVStack(alignment: .leading, spacing: videoGridRowSpacing) {
                ForEach(Array(stride(from: 0, to: videos.count, by: columnCount)), id: \.self) { startIdx in
                    let rowVideos = Array(videos[startIdx..<min(startIdx + columnCount, videos.count)])
                    // Equatable: a new page redraws only the new lines, not every line built so far.
                    TVVideoGridLine(videos: rowVideos, columnCount: columnCount, onSelect: onSelect)
                        .equatable()
                        .onAppear {
                            if rowVideos.last?.id == videos.last?.id { loadMore?() }
                        }
                }
            }
            .padding(.horizontal, 0)
            .padding(.vertical, 8)
            .focusSection()
        }
    }
}
