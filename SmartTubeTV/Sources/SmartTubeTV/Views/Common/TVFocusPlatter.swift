import SwiftUI

// MARK: - Focus platter
//
// tvOS shows a focused List or Form row on a white platter, its label in black. Views that
// take focus outside a List (a comment, a line of release notes, the sign-in code) use the
// same look from here, so every focusable row in the app matches the system's.

extension View {
    /// The system row look for a view whose focus is tracked by hand: the white platter, the
    /// label colour on it, and the small lift of a focused row.
    func focusPlatter(isFocused: Bool, isPressed: Bool = false, scale: CGFloat = 1.02) -> some View {
        foregroundStyle(isFocused ? Color.black : Color.primary)
            .background(
                isFocused ? Color.white : Color.clear,
                in: .rect(cornerRadius: TVCornerRadius.row, style: .continuous)
            )
            .scaleEffect(isPressed ? 0.98 : (isFocused ? scale : 1))
            .shadow(color: .black.opacity(isFocused ? 0.3 : 0), radius: 18, y: 10)
            .animation(.easeOut(duration: 0.15), value: isFocused)
    }

    /// A List or Form button's label in the label colour, like a toggle's, instead of the
    /// accent colour a button gives its label: black on the white focus platter, primary
    /// otherwise.
    func platterLabelColor() -> some View {
        modifier(PlatterLabelColor())
    }
}

/// The system toggle with its label in the label colour (`platterLabelColor`), not the accent
/// colour a toggle gives its label.
struct PlatterLabelToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        // `.automatic`: the inner toggle would otherwise take this style again.
        Toggle(isOn: configuration.$isOn) { configuration.label.platterLabelColor() }
            .toggleStyle(.automatic)
    }
}

private struct PlatterLabelColor: ViewModifier {
    @Environment(\.isFocused) private var isFocused

    func body(content: Content) -> some View {
        content.foregroundStyle(isFocused ? Color.black : Color.primary)
    }
}
