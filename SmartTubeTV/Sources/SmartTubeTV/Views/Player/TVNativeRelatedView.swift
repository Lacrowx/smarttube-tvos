import SmartTubeCore
import SwiftUI

/// Related videos for the playing video, as one horizontal row of cards. Selecting a card
/// plays it in the same player, like Next Video does with the first one.
struct TVNativeRelatedView: View {
    let vm: PlaybackViewModel

    private static let cardWidth: CGFloat = 360

    var body: some View {
        TVInfoPanel {
            if vm.relatedVideos.isEmpty {
                Text("No related videos")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 40)
                    .focusable()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 40) {
                        ForEach(vm.relatedVideos) { video in
                            TVRelatedCard(
                                video: video, width: Self.cardWidth, thumbnails: ThumbnailOptions(vm.settings)
                            ) {
                                AppLogger.logIntendedVideo(id: video.id, title: video.title)
                                vm.load(video: video)
                            }
                        }
                    }
                    .padding(.horizontal, 40)
                    .padding(.vertical, 24)
                }
                .focusSection()
            }
        }
    }
}

/// A video card for the Related tab. Self-contained on purpose: the info panel's hosting
/// controllers sit outside the app's SwiftUI tree, so VideoCardView's @Environment services
/// (AuthService, SettingsStore, ...) are missing there and it traps on first draw.
private struct TVRelatedCard: View {
    let video: Video
    let width: CGFloat
    let thumbnails: ThumbnailOptions
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    ThumbnailImage(
                        urls: ([video.thumbnailURL].compactMap { $0 } + video.thumbnailFallbackURLs).uniqued(),
                        maxPointSize: width * 1.2, deArrowVideoId: thumbnails.deArrowVideoId(for: video)
                    ) { _ in
                        ArtworkPlaceholder()
                    }
                    .frame(width: width, height: width * 9 / 16)
                    .clipped()
                    if let duration = video.duration, duration > 0 {
                        Text(video.formattedDuration).thumbnailBadge()
                    }
                }
                .clipShape(.rect(cornerRadius: TVCornerRadius.thumbnail))
                .hoverEffect(.highlight)
                VStack(alignment: .leading, spacing: 2) {
                    VideoTitle(video: video, deArrow: thumbnails.deArrow)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    Text(video.channelTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    let views = video.formattedViewCount
                    if !views.isEmpty {
                        Text(views)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(.borderless)
    }
}
