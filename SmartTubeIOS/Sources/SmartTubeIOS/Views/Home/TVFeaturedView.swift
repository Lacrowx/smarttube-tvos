#if os(tvOS)
import SmartTubeIOSCore
import SwiftUI

// MARK: - TVFeaturedView
//
// The top of the tvOS Home screen: one large video at a time (new uploads from subscriptions
// and recommendations). The whole area is one focusable card, with no buttons: Left/Right
// steps through the featured videos, Select plays, and a long press opens the same actions
// as any other card (Watch Later, Open Channel, …). Without focus the videos advance every
// `autoAdvanceInterval` seconds.

struct TVFeaturedView: View {
    let items: [FeaturedVideo]
    let onPlay: (Video) -> Void
    /// Focus moved into the featured area (the Home screen scrolls back to the top).
    var onFocusEnter: () -> Void = {}

    /// Runs under the tab bar, so it is taller than the visible artwork below the bar.
    static let height: CGFloat = 760
    /// Room for the tab bar at the top of the artwork.
    private static let tabBarClearance: CGFloat = 160
    private static let autoAdvanceInterval: Duration = .seconds(10)

    @Environment(AuthService.self) private var auth
    @Environment(\.innerTubeAPI) private var api
    @State private var index = 0
    @State private var alert: DownloadAlertItem?
    @FocusState private var isFocused: Bool

    private var current: FeaturedVideo? {
        items.isEmpty ? nil : items[min(index, items.count - 1)]
    }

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
            // The artwork runs under the tab bar; the focusable card starts below it, or Up
            // from the card would never reach the tab bar (it would sit inside the card).
            artwork(current.video)
                .brightness(isFocused ? 0.04 : -0.06)
                .animation(.easeInOut(duration: 0.2), value: isFocused)
            cardButton(current)
                .padding(.top, Self.tabBarClearance)
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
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
        .focused($isFocused)
        .contextMenu {
            TVFeaturedMenuItems(
                video: current.video, isSignedIn: auth.isSignedIn,
                onWatchLater: { saveToWatchLater(current.video) })
        }
        .onMoveCommand { direction in
            switch direction {
            case .right: step(by: 1)
            case .left: step(by: -1)
            default: break
            }
        }
        .accessibilityIdentifier(AccessibilityID.homeFeaturedPlay)
        .accessibilityLabel(current.video.title)
        .accessibilityHint("Swipe left or right for more videos. Press and hold for more options.")
        .onChange(of: isFocused) { _, focused in
            if focused { onFocusEnter() }
        }
        .task(id: isFocused) {
            // Auto-advance only while focus is elsewhere.
            guard !isFocused, items.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.autoAdvanceInterval)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.6)) { index = (index + 1) % items.count }
            }
        }
        .onChange(of: items.map(\.video.id)) { _, _ in index = 0 }
        .alert(item: $alert) { item in
            Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
        }
    }

    // MARK: - Artwork (content: no glass)

    private func artwork(_ video: Video) -> some View {
        ZStack {
            AsyncImage(url: video.thumbnailURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.black
            }
            TVHighResThumbnail(urls: [video.maxResThumbnailURL].compactMap { $0 } + video.highResThumbnailFallbackURLs)
        }
        .id(video.id)
        .transition(.opacity)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .clipped()
        // Keeps the text legible over any artwork; plain shading on the image, not glass.
        .overlay {
            LinearGradient(
                stops: [.init(color: .black.opacity(0.85), location: 0), .init(color: .clear, location: 0.75)],
                startPoint: .bottomLeading, endPoint: .topTrailing)
        }
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .bottom, endPoint: .top)
                .frame(height: 160)
        }
    }

    // MARK: - Text

    private func info(_ item: FeaturedVideo) -> some View {
        let video = item.video
        return VStack(alignment: .leading, spacing: 12) {
            Text(label(for: item))
                .font(.callout.weight(.semibold))
                .foregroundStyle(.white.opacity(0.8))
            Text(video.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .frame(maxWidth: 1100, alignment: .leading)
            Text(metadata(video))
                .font(.callout)
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
            playHint
                .padding(.top, 16)
        }
    }

    /// Shows that Select plays; only while the card has focus. A label, not a button.
    private var playHint: some View {
        Label("Play", systemImage: AppSymbol.play)
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 32)
            .padding(.vertical, 16)
            .glassEffect(.regular.tint(.red), in: Capsule())
            .opacity(isFocused ? 1 : 0)
            .animation(.easeInOut(duration: 0.2), value: isFocused)
            .accessibilityHidden(true)
    }

    private var pageDots: some View {
        HStack(spacing: 10) {
            Image(systemName: AppSymbol.chevronLeft)
                .opacity(isFocused ? 0.8 : 0)
            ForEach(items.indices, id: \.self) { dot in
                Circle()
                    .fill(.white.opacity(dot == index ? 1 : 0.4))
                    .frame(width: 10, height: 10)
            }
            Image(systemName: AppSymbol.chevronRight)
                .opacity(isFocused ? 0.8 : 0)
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(.white)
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

    private func saveToWatchLater(_ video: Video) {
        Task {
            do {
                let setVideoId = try await api.addToWatchLater(videoId: video.id)
                WatchLaterMembershipStore.shared.markSaved(video, setVideoId: setVideoId)
                alert = DownloadAlertItem(
                    title: String(localized: "Saved to Watch Later", bundle: .module),
                    message: String(
                        localized: "\"\(video.title)\" was added to your Watch Later playlist.", bundle: .module))
            } catch {
                alert = DownloadAlertItem(
                    title: String(localized: "Could Not Save", bundle: .module), message: error.localizedDescription)
            }
        }
    }

    // MARK: - Text

    private func label(for item: FeaturedVideo) -> String {
        switch item.source {
        case .subscription: return String(localized: "New from \(item.video.channelTitle)", bundle: .module)
        case .recommended: return String(localized: "Recommended", bundle: .module)
        }
    }

    private func metadata(_ video: Video) -> String {
        [
            video.channelTitle,
            video.publishedTimeText ?? "",
            video.formattedDuration,
            video.formattedViewCount,
        ]
        .filter { !$0.isEmpty }
        .joined(separator: " · ")
    }
}

// MARK: - Long-press menu

/// The featured video's long-press menu: the common card actions.
private struct TVFeaturedMenuItems: View {
    let video: Video
    let isSignedIn: Bool
    let onWatchLater: () -> Void
    @Environment(\.innerTubeAPI) private var api

    var body: some View {
        if isSignedIn {
            Button(action: onWatchLater) {
                Label("Save to Watch Later", systemImage: AppSymbol.watchLater)
            }
        }
        if let channelId = video.channelId, !channelId.isEmpty {
            Button {
                NotificationCenter.default.post(
                    name: .openChannel, object: nil,
                    userInfo: ["channelId": channelId, "channelTitle": video.channelTitle])
            } label: {
                Label("Open Channel", systemImage: AppSymbol.personRectangle)
            }
        }
        Button {
            Task { await CurrentQueueStore.shared.append(video) }
        } label: {
            Label("Add to Queue", systemImage: "text.badge.plus")
        }
        if isSignedIn {
            Button(role: .destructive) {
                Task {
                    if let token = video.notInterestedToken {
                        try? await api.sendFeedback(token: token)
                    } else {
                        try? await api.sendFeedbackForVideo(videoId: video.id, iconType: "NOT_INTERESTED")
                    }
                    NotificationCenter.default.post(
                        name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": video.id])
                }
            } label: {
                Label("Not Interested", systemImage: "hand.raised")
            }
        }
    }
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
#endif
