import SmartTubeCore
import SwiftUI

// MARK: - ShortsCardView

struct ShortsCardView: View {
    let video: Video
    /// Settings › DeArrow: community titles.
    var deArrow = false
    let onTap: () -> Void

    /// Primary thumbnail URL: portrait oardefault.jpg when the API provided one
    /// (reelItemRenderer), landscape thumbnailURL otherwise.
    /// YouTube returns HTTP 200 with a blank black image for oardefault.jpg when
    /// no portrait thumbnail exists, so we skip it for non-reelItemRenderer Shorts.
    private var primaryURL: URL? {
        video.hasPortraitThumbnail ? video.portraitThumbnailURL : video.thumbnailURL
    }

    /// A 9:16 card is about 360 points tall; a 16:9 image filling it is 640 wide.
    private static let thumbnailPoints: CGFloat = 640

    @FocusState private var isFocused: Bool

    var body: some View {
        // The card is the button, so a long press reaches its context menu (inside a
        // button's label it never would) and Select plays. Only the thumbnail lifts; the title
        // sits under it, like a video card's.
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                thumbnail.hoverEffect(.highlight)
                VideoTitle(video: video, deArrow: deArrow)
                    .font(.caption.weight(.medium))
                    .lineLimit(2, reservesSpace: true)
                    .offset(y: isFocused ? VideoCardView.focusLiftClearance : 0)
                    .animation(.easeOut(duration: 0.2), value: isFocused)
            }
        }
        .buttonStyle(.borderless)
        .focused($isFocused)
        .contextMenu { VideoActionsMenu(video: video, context: .short) }
    }

    private var thumbnail: some View {
        Color.clear
            .aspectRatio(9 / 16, contentMode: .fit)
            .overlay {
                // A landscape fallback is cropped to portrait: loaded wide enough for the card's height.
                ThumbnailImage(
                    urls: ([primaryURL].compactMap { $0 } + video.thumbnailFallbackURLs).uniqued(),
                    maxPointSize: Self.thumbnailPoints
                ) { failed in
                    ArtworkPlaceholder(isLoading: !failed)
                }
            }
            .clipShape(.rect(cornerRadius: TVCornerRadius.thumbnail))
            .overlay(alignment: .bottomTrailing) {
                let duration = video.formattedDuration
                if !duration.isEmpty { Text(duration).thumbnailBadge() }
            }
    }
}
