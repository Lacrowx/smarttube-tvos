import SmartTubeCore
import SwiftUI

/// The creator's end cards, together in one bubble in the corner instead of over the video. A
/// line around it runs down until the next video plays; once the video has ended it also holds
/// the Up Next countdown. Left and Right highlight a card, Select opens it.
struct TVEndScreenBubble: View {
    let vm: PlaybackViewModel

    private static let cardWidth: CGFloat = 220
    private static let spacing: CGFloat = 18
    @State private var revealed = false

    var body: some View {
        let cards = vm.endScreenCards
        let pick = vm.endScreenPick.flatMap { cards.indices.contains($0) ? $0 : nil }
        let rowWidth = CGFloat(cards.count) * Self.cardWidth + CGFloat(max(cards.count - 1, 0)) * Self.spacing
        VStack(alignment: .leading, spacing: 16) {
            header
                .frame(width: max(rowWidth, 460), alignment: .leading)
            HStack(alignment: .top, spacing: Self.spacing) {
                ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                    TVEndScreenCard(
                        card: card, width: Self.cardWidth, highlighted: index == pick,
                        thumbnails: ThumbnailOptions(vm.settings)
                    )
                    .opacity(revealed ? 1 : 0)
                    .offset(y: revealed ? 0 : 18)
                    .animation(.spring(duration: 0.5, bounce: 0.3).delay(0.08 * Double(index)), value: revealed)
                }
            }
        }
        .glassPanel()
        .overlay { TVEndScreenCountdownLine(vm: vm, cornerRadius: TVCornerRadius.panel) }
        .animation(.snappy(duration: 0.25), value: pick)
        .onAppear { revealed = true }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.playerEndScreen)
    }

    /// "From the creator", and once the video has ended, what plays next and when.
    private var header: some View {
        HStack(spacing: 16) {
            Label("From the creator", systemImage: AppSymbol.endScreenChoose)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let upNext = vm.upNext {
                Text("Up Next in \(upNext.secondsLeft) · \(title(of: upNext.video))")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
        }
    }

    private func title(of video: Video) -> String {
        VideoTitle.known(for: video, deArrow: vm.settings.deArrowEnabled)
    }
}

/// The line around the bubble: it gets shorter as the wait for the next video runs out. Drawn
/// every frame from the player's own clock, so it runs down smoothly; between the Up Next
/// countdown's one-second steps it runs on from the last step.
private struct TVEndScreenCountdownLine: View {
    let vm: PlaybackViewModel
    let cornerRadius: CGFloat

    private static let lineWidth: CGFloat = 4
    @State private var lastUpNextStep = Date()

    var body: some View {
        TimelineView(.animation) { context in
            RoundedRectangle(cornerRadius: cornerRadius - Self.lineWidth / 2)
                .trim(from: 0, to: vm.endScreenRemaining(upNextLeft: upNextLeft(at: context.date)))
                .stroke(.primary.opacity(0.85), style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                .padding(Self.lineWidth / 2)
        }
        .onChange(of: vm.upNext?.secondsLeft) { lastUpNextStep = Date() }
        .accessibilityHidden(true)
    }

    private func upNextLeft(at date: Date) -> TimeInterval? {
        guard let secondsLeft = vm.upNext?.secondsLeft else { return nil }
        let sinceStep = min(max(date.timeIntervalSince(lastUpNextStep), 0), 1)
        return max(TimeInterval(secondsLeft) - sinceStep, 0)
    }
}

/// One card: a video's or playlist's thumbnail, with its title and what it is. The highlighted
/// one's picture lifts like a focused card (the bubble itself takes no focus: Left and Right
/// move the highlight).
private struct TVEndScreenCard: View {
    let card: EndCard
    let width: CGFloat
    let highlighted: Bool
    let thumbnails: ThumbnailOptions

    /// What a video card opens, for its DeArrow title and thumbnail.
    private var video: Video? {
        card.videoId.map { Video(id: $0, title: card.title, channelTitle: "") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            artwork
                .frame(width: width, height: width * 9 / 16)
                .clipShape(.rect(cornerRadius: TVCornerRadius.thumbnail))
                .scaleEffect(highlighted ? 1.12 : 1, anchor: .bottom)
                .shadow(color: .black.opacity(highlighted ? 0.5 : 0), radius: 16, y: 10)
            VStack(alignment: .leading, spacing: 4) {
                title
                    .font(.caption.weight(.semibold))
                    .lineLimit(2, reservesSpace: true)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
        }
        .zIndex(highlighted ? 1 : 0)
        .accessibilityElement()
        .accessibilityLabel(video.map { VideoTitle.known(for: $0, deArrow: thumbnails.deArrow) } ?? card.title)
        .accessibilityAddTraits(highlighted ? .isSelected : [])
        .accessibilityIdentifier(AccessibilityID.playerEndCard(card.id))
    }

    @ViewBuilder private var title: some View {
        if let video {
            VideoTitle(video: video, deArrow: thumbnails.deArrow)
        } else {
            Text(card.title)
        }
    }

    private var artwork: some View {
        ThumbnailImage(
            urls: [card.thumbnailURL].compactMap { $0 }, maxPointSize: width * 1.12,
            deArrowVideoId: video.flatMap { thumbnails.deArrowVideoId(for: $0) }
        ) { _ in
            ArtworkPlaceholder()
        }
    }

    /// "Video · 1.2M views", "Playlist · by …".
    private var detail: String {
        let kind =
            card.style == .playlist
            ? String(localized: "Playlist") : String(localized: "Video")
        guard let metadata = card.metadata, !metadata.isEmpty else { return kind }
        return kind + " · " + metadata
    }
}
