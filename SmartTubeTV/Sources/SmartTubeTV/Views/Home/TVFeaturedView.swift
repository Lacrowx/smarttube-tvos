import SmartTubeCore
import SwiftUI

// MARK: - TVFeaturedView
//
// The top of the tvOS Home screen: one large video at a time (new uploads from subscriptions
// and recommendations). The whole area is one focusable card, with no buttons: Left/Right
// steps through the featured videos (Left on the first opens the sidebar; the other way round in
// Arabic), Select plays, and a
// long press opens the same actions as any other card (Watch Later, Open Channel, …). Without
// focus the videos advance every `autoAdvanceInterval` seconds.

struct TVFeaturedView: View {
    let items: [FeaturedVideo]
    let onPlay: (Video) -> Void
    /// Focus moved into the featured area (the Home screen scrolls back to the top).
    var onFocusEnter: () -> Void = {}
    /// A player is open over Home: the videos don't advance behind it.
    var isPaused = false

    /// Runs under the sidebar's label, so it is taller than the visible artwork below that.
    static let height: CGFloat = 760
    /// The artwork spans the screen.
    private static let artworkWidth: CGFloat = 1920
    /// Room for the sidebar's label at the top of the artwork.
    private static let sidebarLabelClearance: CGFloat = 160
    private static let autoAdvanceInterval: Duration = .seconds(10)

    private enum FocusTarget { case card, previous }

    @State private var index = 0
    @FocusState private var focus: FocusTarget?
    @Environment(SettingsStore.self) private var store
    @Environment(\.layoutDirection) private var layoutDirection

    private var thumbnails: ThumbnailOptions { ThumbnailOptions(store.settings) }

    private var current: FeaturedVideo? {
        items.isEmpty ? nil : items[min(index, items.count - 1)]
    }

    private var isFocused: Bool { focus != nil }

    var body: some View {
        if let current {
            card(current)
                // A container around the card, so the card keeps its own identifier.
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(AccessibilityID.homeFeatured)
        }
    }

    private func card(_ current: FeaturedVideo) -> some View {
        ZStack(alignment: .bottomLeading) {
            // The artwork runs under the sidebar's label; the focusable card starts below it.
            artwork(current.video)
                .brightness(isFocused ? 0.04 : -0.06)
                .animation(.easeInOut(duration: 0.2), value: isFocused)
            HStack(spacing: 0) {
                if index > 0 { previousCatcher }
                cardButton(current)
            }
            .padding(.top, Self.sidebarLabelClearance)
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
    }

    /// On the side of the sidebar: takes the focus Left (Right in Arabic) would otherwise give the sidebar, steps back and returns it.
    private var previousCatcher: some View {
        Color.clear
            .frame(width: 1)
            .focusable()
            .focused($focus, equals: .previous)
            .accessibilityHidden(true)
            .onChange(of: focus) { _, target in
                guard target == .previous else { return }
                step(by: -1)
                focus = .card
            }
    }

    private func cardButton(_ current: FeaturedVideo) -> some View {
        Button {
            onPlay(current.video)
        } label: {
            ZStack(alignment: .bottomLeading) {
                info(current)
                    .padding(.horizontal, 80)
                    .padding(.bottom, 56)
                pageDots
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 80)
                    .padding(.bottom, 64)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(TVFeaturedCardStyle())
        .focused($focus, equals: .card)
        .contextMenu { VideoActionsMenu(video: current.video, context: .featured) }
        .loadsChannelForMenu(of: current.video, isFocused: isFocused)
        .onMoveCommand { direction in
            if direction == layoutDirection.towardsNext { step(by: 1) }
        }
        .accessibilityIdentifier(AccessibilityID.homeFeaturedPlay)
        .accessibilityLabel(VideoTitle.known(for: current.video, deArrow: thumbnails.deArrow))
        .accessibilityHint("Swipe left or right for more videos. Press and hold for more options.")
        .onChange(of: isFocused) { _, focused in
            if focused { onFocusEnter() }
        }
        .task(id: isFocused || isPaused ? 0 : items.count) {
            // Auto-advance only while focus is elsewhere and no player is open.
            guard !isFocused, !isPaused, items.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.autoAdvanceInterval)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.6)) { index = (index + 1) % items.count }
            }
        }
        .onChange(of: items.map(\.video.id)) { _, _ in index = 0 }
    }

    // MARK: - Artwork (content: no glass)

    private func artwork(_ video: Video) -> some View {
        // One image: the largest that exists, the feed's own thumbnail last.
        let urls = [video.maxResThumbnailURL].compactMap { $0 } + video.highResThumbnailFallbackURLs
        return ThumbnailImage(
            urls: (urls + [video.thumbnailURL].compactMap { $0 }).uniqued(), maxPointSize: Self.artworkWidth,
            deArrowVideoId: thumbnails.deArrowVideoId(for: video)
        ) { _ in
            ArtworkPlaceholder()
        }
        .id(video.id)
        .transition(.opacity)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .clipped()
        // Fades into the page below and toward the text on the left, so the text sits on the
        // page's own background.
        .fadesIntoPage(fadeStart: 0.4, leadingOpacity: 0.35)
    }

    // MARK: - Text

    private func info(_ item: FeaturedVideo) -> some View {
        let video = item.video
        return VStack(alignment: .leading, spacing: 12) {
            Text(label(for: item))
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
            VideoTitle(video: video, deArrow: thumbnails.deArrow)
                .font(.title2.weight(.bold))
                .lineLimit(2)
                .frame(maxWidth: 1100, alignment: .leading)
            VideoMetadataLine(video: video, text: metadata(video))
                .font(.callout)
                .foregroundStyle(.secondary)
            playHint
                .padding(.top, 16)
        }
    }

    /// Shows that Select plays; only while the card has focus. A label, not a button.
    private var playHint: some View {
        Label("Play", systemImage: AppSymbol.play)
            .font(.headline)
            .foregroundStyle(store.settings.accentColor.labelColor)
            .glassCapsule(tint: store.settings.accentColor.resolved)
            .opacity(isFocused ? 1 : 0)
            .animation(.easeInOut(duration: 0.2), value: isFocused)
            .accessibilityHidden(true)
    }

    private var pageDots: some View {
        HStack(spacing: 10) {
            Image(systemName: AppSymbol.chevronBackward)
                .opacity(isFocused && index > 0 ? 0.8 : 0)
            ForEach(items.indices, id: \.self) { dot in
                Circle()
                    .fill(.primary.opacity(dot == index ? 1 : 0.35))
                    .frame(width: 10, height: 10)
            }
            Image(systemName: AppSymbol.chevronForward)
                .opacity(isFocused ? 0.8 : 0)
        }
        .font(.callout.weight(.semibold))
        .opacity(items.count > 1 ? 1 : 0)
        .accessibilityHidden(true)
    }

    // MARK: - Actions

    private func step(by offset: Int) {
        guard items.count > 1 else { return }
        withAnimation(.easeInOut(duration: 0.4)) {
            index = (index + offset + items.count) % items.count
        }
    }

    // MARK: - Text

    private func label(for item: FeaturedVideo) -> String {
        switch item.source {
        case .subscription: return String(localized: "New from \(item.video.channelTitle)")
        case .recommended: return String(localized: "Recommended")
        }
    }

    private func metadata(_ video: Video) -> String {
        [
            video.channelTitle,
            video.localizedAge ?? "",
            video.formattedDuration,
            video.formattedViewCount,
        ]
        .filter { !$0.isEmpty }
        .joined(separator: " · ")
    }
}

extension LayoutDirection {
    /// The way to the next item of a row.
    var towardsNext: MoveCommandDirection { self == .rightToLeft ? .left : .right }
}

// MARK: - Card style

/// The featured card has no lift (a full-width card has no room to grow); the artwork
/// brightens and the Play hint shows focus. It dims while pressed.
private struct TVFeaturedCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}
