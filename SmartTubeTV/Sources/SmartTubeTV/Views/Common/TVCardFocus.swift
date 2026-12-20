import SwiftUI

// MARK: - Card focus
//
// How a focused card stands out: the lift, and an outline around its picture. Among many
// pictures the lift alone is easy to miss.

extension View {
    /// The system's lift for a card's picture, with the outline.
    func focusedCardLift() -> some View {
        // The outline goes on last and grows by itself: the system's effect cuts off what reaches
        // outside the picture.
        hoverEffect(.highlight)
            .modifier(FocusRing(cornerRadius: CardLift.cornerRadius, scale: CardLift.scale))
    }

    /// The text under a card's picture: it moves down with focus, so the lifted picture and its
    /// outline don't cover it.
    func clearsFocusedCardLift() -> some View {
        modifier(ClearsCardLift())
    }
}

enum CardLift {
    /// How much the system's highlight effect enlarges a focused picture.
    static let scale: CGFloat = 1.1
    /// The effect rounds a wide picture more (about 21) than a portrait one (12). An outline in
    /// between covers the corners of both without a gap.
    static let cornerRadius: CGFloat = 18
    /// How far the lifted picture and its outline reach below the picture's frame.
    static let clearance: CGFloat = 20
}

/// An outline on the edge of a focused card's picture.
struct FocusRing: ViewModifier {
    /// The picture's own corner radius.
    let cornerRadius: CGFloat
    var scale: CGFloat = 1
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accentChoice) private var accentChoice

    private static let lineWidth: CGFloat = 6
    /// How far it reaches outside the picture. The rest lies on the picture, so no gap opens
    /// while the lifted picture tilts.
    private static let reach: CGFloat = 4

    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: cornerRadius + Self.reach)
                .strokeBorder(accentChoice.color ?? .primary, lineWidth: Self.lineWidth)
                .padding(-Self.reach)
                .scaleEffect(isFocused ? scale : 1)
                .opacity(isFocused ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}

private struct ClearsCardLift: ViewModifier {
    @Environment(\.isFocused) private var isFocused

    func body(content: Content) -> some View {
        content
            .offset(y: isFocused ? CardLift.clearance : 0)
            .animation(.easeOut(duration: 0.2), value: isFocused)
    }
}
