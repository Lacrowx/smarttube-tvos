import SmartTubeCore
import SwiftUI

// MARK: - Corner radii
//
// The app's few corner sizes. Liquid Glass shapes read as one family when they nest: a panel's
// corner is the corner of what it holds plus the panel's padding (12 + 24 = 36).

enum TVCornerRadius {
    /// Small thumbnails, such as a list row's.
    static let smallThumbnail: CGFloat = 8
    /// Thumbnails, artwork and the tiles beside them.
    static let thumbnail: CGFloat = 12
    /// Focused rows and boxes inside a page or panel.
    static let row: CGFloat = 24
    /// Panels: everything that floats over video or artwork, and the page's banners.
    static let panel: CGFloat = 36
    /// A panel's padding, which keeps a thumbnail's corners concentric with the panel's.
    static let panelPadding: CGFloat = 24
}

// MARK: - Glass surfaces

/// How much room a glass capsule leaves around its label.
enum GlassCapsuleSize {
    /// Notices and labels next to other controls.
    case small
    /// A capsule that stands on its own, such as the Skip button or a badge over the page.
    case regular

    fileprivate var insets: EdgeInsets {
        switch self {
        case .small: EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        case .regular: EdgeInsets(top: 16, leading: 32, bottom: 16, trailing: 32)
        }
    }
}

extension View {
    /// Content on a Liquid Glass panel: anything that floats over video or artwork. The glass
    /// keeps the content legible over any picture, so nothing is shaded underneath it.
    func glassPanel(padding: CGFloat = TVCornerRadius.panelPadding) -> some View {
        glassPanel(insets: EdgeInsets(top: padding, leading: padding, bottom: padding, trailing: padding))
    }

    /// A glass panel that leaves different room around its content on each side.
    func glassPanel(insets: EdgeInsets) -> some View {
        self.padding(insets)
            .glassEffect(.regular, in: .rect(cornerRadius: TVCornerRadius.panel))
    }

    /// A short label on a glass capsule.
    func glassCapsule(_ size: GlassCapsuleSize = .regular, tint: Color? = nil) -> some View {
        padding(size.insets)
            .glassEffect(.regular.tint(tint), in: .capsule)
    }

    /// A label that Select presses without moving the focus to it: it looks like a focused button.
    func focusedCapsule() -> some View {
        padding(GlassCapsuleSize.regular.insets)
            .foregroundStyle(.black)
            .background(.white, in: .capsule)
            .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
    }

    /// A badge on a thumbnail (duration, LIVE, saved): a small glass capsule in its corner.
    /// Dark in both themes: in the light theme the text was black, also on a dark picture.
    func thumbnailBadge(tint: Color? = nil) -> some View {
        font(.caption2.weight(.semibold))
            .monospacedDigit()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(.white)
            .glassEffect(.regular.tint(tint), in: .capsule)
            .environment(\.colorScheme, .dark)
            .padding(6)
    }
}

// MARK: - Action button styles
//
// One definition for the buttons of empty states, sign-in and headers. On tvOS they are
// Liquid Glass, which brings the system focus treatment (focused glass lights up and
// lifts).

/// Prominent glass in the accent colour (the one chosen in Settings, else red), so a screen's
/// main action stands out from the others. Not `.glassProminent`: with focus its label takes the
/// accent colour, which is hard to read on the light glass.
struct TVProminentGlassButtonStyle: PrimitiveButtonStyle {
    @Environment(SettingsStore.self) private var store

    func makeBody(configuration: Configuration) -> some View {
        let choice = store.settings.accentColor
        let accent = choice.resolved
        if #available(tvOS 26.1, *) {
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label.modifier(AccentGlassLabelColor(isOnBrightAccent: choice.isBright))
            }
            .buttonStyle(GlassButtonStyle(.regular.tint(accent)))
        } else {
            Button(configuration).buttonStyle(.glassProminent).tint(accent)
        }
    }
}

/// White on the accent colour, black on the light glass with focus. A bright accent (yellow, mint)
/// stays bright on the light theme's glass, so black there too; the dark theme's glass dims it.
private struct AccentGlassLabelColor: ViewModifier {
    let isOnBrightAccent: Bool
    @Environment(\.isFocused) private var isFocused
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let isOnLightColor = isFocused || (isOnBrightAccent && colorScheme == .light)
        content.foregroundStyle(isOnLightColor ? .black : .white)
    }
}

extension View {
    /// The main action of a screen or empty state (Sign In, Retry, Refresh, Search).
    @ViewBuilder func primaryActionButtonStyle() -> some View {
        buttonStyle(TVProminentGlassButtonStyle())
    }

    /// A secondary action next to content (Follow, Cancel).
    @ViewBuilder func secondaryActionButtonStyle() -> some View {
        buttonStyle(.glass)
    }
}

// MARK: - TVChipButtonStyle
//
// The one definition of a chip-bar chip on tvOS: glass, with the selected chip tinted in the
// accent colour, so focused and selected look different in both themes.

struct TVChipButtonStyle: PrimitiveButtonStyle {
    let isSelected: Bool
    @Environment(SettingsStore.self) private var store

    func makeBody(configuration: Configuration) -> some View {
        // Two button styles would make a chosen chip a new view, which loses its focus.
        if #available(tvOS 26.1, *) {
            let tint = isSelected ? store.settings.accentColor.resolved : nil
            Button(configuration).buttonStyle(GlassButtonStyle(.regular.tint(tint)))
        } else if isSelected {
            Button(configuration).buttonStyle(TVProminentGlassButtonStyle())
        } else {
            Button(configuration).buttonStyle(.glass)
        }
    }
}

extension PrimitiveButtonStyle where Self == TVChipButtonStyle {
    static func tvChip(isSelected: Bool) -> TVChipButtonStyle { TVChipButtonStyle(isSelected: isSelected) }
}
