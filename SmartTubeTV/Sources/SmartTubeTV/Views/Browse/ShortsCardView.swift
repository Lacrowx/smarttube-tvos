import SmartTubeCore
import SwiftUI

// MARK: - ShortsCardView
//
// Portrait (9:16) card for a single YouTube Short.
// Shows the thumbnail cropped to portrait with a dark gradient overlay
// and the title text at the bottom.  Used in the Home rows.

struct ShortsCardView: View {
    let video: Video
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

    var body: some View {
        // The card is the button, so a long press reaches its context menu (inside a
        // button's label it never would) and Select plays.
        Button(action: onTap) {
            card.hoverEffect(.highlight)
        }
        .buttonStyle(.borderless)
        .contextMenu { VideoActionsMenu(video: video, context: .short) }
    }

    private var card: some View {
        ZStack(alignment: .bottom) {
            // A landscape fallback is cropped to portrait: loaded wide enough for the card's height.
            ThumbnailImage(
                urls: ([primaryURL].compactMap { $0 } + video.thumbnailFallbackURLs).uniqued(),
                maxPointSize: Self.thumbnailPoints
            ) { failed in
                Color.secondary.opacity(0.15)
                    .overlay { if !failed { ProgressView().tint(.white) } }
            }

            // Dark gradient + title overlay at the bottom.
            LinearGradient(
                colors: [.clear, .black.opacity(0.75)],
                startPoint: .center,
                endPoint: .bottom
            )
            .overlay(alignment: .bottomLeading) {
                VideoTitle(video: video)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .padding(8)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .bottomTrailing) {
            let dur = video.formattedDuration
            if !dur.isEmpty {
                Text(dur)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.75))
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .padding(6)
            }
        }
    }
}
