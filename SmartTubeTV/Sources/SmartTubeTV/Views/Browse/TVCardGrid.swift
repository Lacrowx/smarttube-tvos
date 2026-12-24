import SmartTubeCore
import SwiftUI

// MARK: - TVCardGrid

/// Lines of cards that aren't videos (channels, playlists), `columns` to a line filling the
/// width like `VideoGrid`'s. Each line is a focus section, as there. A card gets its width.
struct TVCardGrid<Item: Identifiable, Card: View>: View {
    let items: [Item]
    let columns: Int
    let onNearEnd: (() -> Void)?
    let card: (Item, CGFloat) -> Card

    @State private var width: CGFloat = 0
    @Environment(\.cardSize) private var cardSize

    init(
        items: [Item], columns: Int, onNearEnd: (() -> Void)? = nil,
        @ViewBuilder card: @escaping (Item, _ width: CGFloat) -> Card
    ) {
        self.items = items
        self.columns = columns
        self.onNearEnd = onNearEnd
        self.card = card
    }

    private var cardWidth: CGFloat {
        max((width - cardSize.spacing * CGFloat(columns - 1)) / CGFloat(columns), 0)
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: cardSize.spacing) {
            ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                HStack(alignment: .top, spacing: cardSize.spacing) {
                    ForEach(items[start..<min(start + columns, items.count)]) { card($0, cardWidth) }
                }
                .focusSection()
                .task(id: items.count) {
                    if VideoPaging.isNearEnd(lineStart: start, itemCount: items.count, columns: columns) {
                        onNearEnd?()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .padding(.vertical, 8)
        .focusSection()
    }
}

// MARK: - TVChannelCard

/// A channel as a card: its picture in a circle, its name and subscribers.
struct TVChannelCard: View {
    static let columns = 6

    let channel: Channel
    let width: CGFloat
    let action: () -> Void
    @Environment(\.cardSize) private var cardSize

    var body: some View {
        Button(action: action) {
            VStack(spacing: 12) {
                AvatarImage(url: channel.thumbnailURL, size: width)
                    .modifier(FocusRing(cornerRadius: width / 2))
                VStack(spacing: 2) {
                    Text(channel.title.isEmpty ? String(localized: "Unknown channel") : channel.title)
                        .font(cardSize.titleFont)
                        .lineLimit(1)
                    if let subscribers = channel.subscriberCount {
                        Text(subscribers)
                            .font(cardSize.detailFont)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: width)
        }
        .buttonStyle(LiftWhenFocused())
        .returnsFocusFromSidebar()
        .accessibilityIdentifier(AccessibilityID.channelCard(channel.id))
    }
}

/// The card lifts as a whole. The system's highlight effect lifts a rounded square, which
/// shows around a round picture, and `.borderless` draws one faintly even without focus.
private struct LiftWhenFocused: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Lifted(configuration: configuration)
    }

    private struct Lifted: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.98 : (isFocused ? 1.1 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 20, y: 12)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}
