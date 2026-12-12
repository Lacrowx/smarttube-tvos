#if os(tvOS)
import SmartTubeIOSCore
import SwiftUI

private let relatedLog = CrashlyticsLogger(category: "NativePlayer")

/// Related videos for the playing video, as two rows of cards scrolling sideways (the info
/// panel is tall enough for two). Selecting a card plays it in the same player, like Next Video
/// does with the first one.
struct TVNativeRelatedView: View {
    let vm: PlaybackViewModel

    /// Two cards (thumbnail and up to four lines of text) fit the panel's height at this width.
    private static let cardWidth: CGFloat = 320
    private static let rows = [
        GridItem(.flexible(), spacing: 24, alignment: .top),
        GridItem(.flexible(), alignment: .top),
    ]

    var body: some View {
        Group {
            if vm.relatedVideos.isEmpty {
                Text("No related videos")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 40)
                    .focusable()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHGrid(rows: Self.rows, alignment: .top, spacing: 40) {
                        ForEach(vm.relatedVideos) { video in
                            TVRelatedCard(video: video, width: Self.cardWidth) {
                                CrashlyticsLogger.setIntendedVideo(id: video.id, title: video.title)
                                vm.load(video: video)
                            }
                        }
                    }
                    .padding(.horizontal, 40)
                    .padding(.vertical, 20)
                }
                .focusSection()
            }
        }
        .frame(height: TVNativeInfoPanel.height)
    }
}

/// A video card for the Related tab. Self-contained on purpose: the info panel's hosting
/// controllers sit outside the app's SwiftUI tree, so VideoCardView's @Environment services
/// (AuthService, SettingsStore, ...) are missing there and it traps on first draw.
private struct TVRelatedCard: View {
    let video: Video
    let width: CGFloat
    let action: () -> Void

    /// Index into `video.thumbnailFallbackURLs`; -1 = the API-provided `thumbnailURL`.
    @State private var thumbnailFallbackIndex = -1

    /// The thumbnail to try now: the API's URL first, then the static CDN fallbacks
    /// (sddefault, hqdefault, mqdefault) one by one as each fails, like VideoCardView.
    private var thumbnailURL: URL? {
        let fallbacks = video.thumbnailFallbackURLs
        if thumbnailFallbackIndex < 0 { return video.thumbnailURL ?? fallbacks.first }
        return thumbnailFallbackIndex < fallbacks.count ? fallbacks[thumbnailFallbackIndex] : nil
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    AsyncImage(url: thumbnailURL) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        case .failure:
                            Color.secondary.opacity(0.2)
                                .onAppear {
                                    relatedLog.notice(
                                        "[related] thumbnail failed id=\(video.id) url=\(thumbnailURL?.absoluteString ?? "nil")"
                                    )
                                    if thumbnailFallbackIndex + 1 < video.thumbnailFallbackURLs.count {
                                        thumbnailFallbackIndex += 1
                                    }
                                }
                        default:
                            Color.secondary.opacity(0.2)
                        }
                    }
                    .id(thumbnailURL)
                    .frame(width: width, height: width * 9 / 16)
                    .clipped()
                    if let duration = video.duration, duration > 0 {
                        Text(video.formattedDuration)
                            .font(.caption2.monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                            .padding(8)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .hoverEffect(.highlight)
                VStack(alignment: .leading, spacing: 2) {
                    VideoTitle(video: video)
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
#endif
