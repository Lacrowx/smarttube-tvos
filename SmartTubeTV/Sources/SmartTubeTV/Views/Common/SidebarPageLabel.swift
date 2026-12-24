import SwiftUI

// MARK: - SidebarPageLabel
//
// The closed sidebar's label says which section is open, but tvOS scrolls it away with the page
// and has no way to keep it. This one, in the same place and style, takes over then.

extension View {
    func sidebarPageLabel(_ section: AppSection) -> some View {
        modifier(SidebarPageLabel(section: section))
    }
}

private struct SidebarPageLabel: ViewModifier {
    let section: AppSection
    @State private var isSystemLabelGone = false

    /// From here on the system's label has scrolled away.
    private static let scrollDistance: CGFloat = 100
    /// The system label's distance from the screen's top and left edges, and its height.
    private static let screenInset: CGFloat = 50
    private static let height: CGFloat = 59
    /// Where the page, fading out toward the top, is fully visible again: below the label.
    private static let fadeEnd: CGFloat = 140

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > Self.scrollDistance
            } action: { _, isScrolled in
                withAnimation { isSystemLabelGone = isScrolled }
            }
            .mask { fade.ignoresSafeArea() }
            .overlay(alignment: .topLeading) {
                if isSystemLabelGone { label }
            }
    }

    /// Keeps text that scrolls under the label from showing around and through it.
    private var fade: some View {
        VStack(spacing: 0) {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(isSystemLabelGone ? 0 : 1), location: 0.65),
                    .init(color: .black, location: 1),
                ], startPoint: .top, endPoint: .bottom
            )
            .frame(height: Self.fadeEnd)
            Color.black
        }
    }

    private var label: some View {
        HStack(spacing: 13) {
            Image(systemName: section.icon)
                .font(.caption.weight(.semibold))
            Text(section.title)
                .font(.body.bold())
        }
        .padding(.leading, 12)
        .padding(.trailing, 24)
        .frame(height: Self.height)
        .glassEffect(.regular, in: .capsule)
        .padding(Self.screenInset)
        .ignoresSafeArea()
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.sidebarPageLabel)
    }
}
