import SwiftUI
import UIKit

// MARK: - TVSidebarFocusReturn
//
// Right out of the sidebar closes it, and tvOS then focuses the page's first visible control, not the
// card Left came from. Each card tells this how to focus it again while it has focus. UIKit can't do it
// from outside: the focus system ignores requests for SwiftUI's views.

@MainActor
final class TVSidebarFocusReturn {
    private var focusedCard: (id: UUID, focus: () -> Void)?
    private var isInSidebar = false

    /// A section was picked: its page decides where focus starts.
    func sectionPicked() {
        focusedCard = nil
    }

    /// Takes `UIFocusSystem.didUpdateNotification`.
    func focusDidUpdate(_ note: Notification) {
        let context = note.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext
        guard let item = context?.nextFocusedItem else { return }
        let wasInSidebar = isInSidebar
        // The sidebar's entries are the app's only collection view.
        isInSidebar = item is UICollectionViewCell
        if wasInSidebar, !isInSidebar { focusedCard?.focus() }
    }

    fileprivate func cardFocused(_ id: UUID, focus: @escaping () -> Void) {
        focusedCard = (id, focus)
    }

    fileprivate func cardLeft(_ id: UUID) {
        if focusedCard?.id == id, !isInSidebar { focusedCard = nil }
    }
}

extension EnvironmentValues {
    @Entry var sidebarFocusReturn: TVSidebarFocusReturn?
}

extension View {
    /// For a card's button: has focus again when the sidebar it was left for closes.
    func returnsFocusFromSidebar() -> some View {
        modifier(ReturnsFocusFromSidebar())
    }
}

private struct ReturnsFocusFromSidebar: ViewModifier {
    @Environment(\.sidebarFocusReturn) private var focusReturn
    @FocusState private var isFocused: Bool
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .onChange(of: isFocused) { _, focused in
                if focused {
                    focusReturn?.cardFocused(id) { isFocused = true }
                } else {
                    focusReturn?.cardLeft(id)
                }
            }
    }
}
