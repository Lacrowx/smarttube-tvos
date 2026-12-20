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
            .background {
                // The shadow belongs to the platter: on the whole row, text and pictures cast their own.
                RoundedRectangle(cornerRadius: TVCornerRadius.row, style: .continuous)
                    .fill(isFocused ? Color.white : Color.clear)
                    .shadow(color: .black.opacity(isFocused ? 0.3 : 0), radius: 18, y: 10)
            }
            .scaleEffect(isPressed ? 0.98 : (isFocused ? scale : 1))
            .animation(.easeOut(duration: 0.15), value: isFocused)
    }

    /// A List or Form button's label in the label colour, like a toggle's, instead of the
    /// accent colour a button gives its label: black on the white focus platter, primary
    /// otherwise.
    func platterLabelColor() -> some View {
        modifier(PlatterLabelColor())
    }
}

/// A row that stands on its own outside a List or Form, with their look: a filled shape, and the
/// white platter with focus.
struct TVPlatterRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .focusPlatter(isFocused: isFocused, isPressed: configuration.isPressed)
                .background(.fill.tertiary, in: .rect(cornerRadius: TVCornerRadius.row, style: .continuous))
        }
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
