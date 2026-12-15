import SwiftUI
import UIKit

// MARK: - TVLongPressScrollStopper
//
// tvOS opens no context menu while the list still scrolls. After focus moves to another line,
// the list coasts for about a second, the last half of it too slow to see, and a long press
// released before it stops opens nothing. So a held Select stops the coasting list just before
// the menu is due. It sits on the window, to cover every list of cards.

struct TVLongPressScrollStopper: UIViewRepresentable {
    func makeUIView(context: Context) -> StopperView { StopperView() }

    func updateUIView(_ view: StopperView, context: Context) {}

    final class StopperView: UIView, UIGestureRecognizerDelegate {
        /// The system opens a context menu 0.4 s into a press.
        private static let holdDuration: TimeInterval = 0.35

        private var recognizer: UILongPressGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
            guard let window else { return }
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(selectHeld))
            hold.allowedPressTypes = [NSNumber(value: UIPress.PressType.select.rawValue)]
            hold.minimumPressDuration = Self.holdDuration
            hold.cancelsTouchesInView = false
            hold.delegate = self
            window.addGestureRecognizer(hold)
            recognizer = hold
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }

        @objc private func selectHeld(_ hold: UILongPressGestureRecognizer) {
            guard hold.state == .began else { return }
            var environment: UIFocusEnvironment? = window?.windowScene?.focusSystem?.focusedItem
            while let current = environment {
                if let list = current as? UIScrollView, list.isDecelerating {
                    // `stopScrollingAndZooming()` doesn't end a scroll that followed focus.
                    list.setContentOffset(list.contentOffset, animated: false)
                }
                environment = current.parentFocusEnvironment
            }
        }
    }
}
