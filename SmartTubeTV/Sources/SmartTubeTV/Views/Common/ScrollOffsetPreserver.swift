import SwiftUI

// MARK: - ScrollOffsetStore

/// Reference-type container that captures a weak reference to the nearest
/// ancestor `UIScrollView`. All access must happen on the main thread / actor.
final class ScrollOffsetStore: @unchecked Sendable {
    weak var scrollView: UIScrollView?
}

// MARK: - ScrollOffsetReader

/// Stores a weak reference to the nearest ancestor `UIScrollView` in a `ScrollOffsetStore`.
/// Defers one run-loop tick so the view is in the hierarchy before the walk-up.
///
/// Place unconditionally inside the `ScrollView` content.
///
/// ```swift
/// @State private var scrollStore = ScrollOffsetStore()
///
/// ScrollView {
///     ScrollOffsetReader(store: scrollStore).frame(width: 0, height: 0)
/// }
/// // In onDisappear (always on @MainActor) — read live offset before the view
/// // leaves the window:
/// savedOffset = scrollStore.scrollView?.contentOffset.y ?? 0
/// ```
struct ScrollOffsetReader: UIViewRepresentable {
    let store: ScrollOffsetStore

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isHidden = true
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        guard store.scrollView == nil else { return }
        DispatchQueue.main.async { [weak uiView] in
            guard let uiView, store.scrollView == nil else { return }
            var cursor: UIView? = uiView.superview
            while let current = cursor {
                if let sv = current as? UIScrollView {
                    store.scrollView = sv
                    return
                }
                cursor = current.superview
            }
        }
    }
}

// MARK: - ScrollOffsetRestorer

/// A zero-size `UIViewRepresentable` that restores the scrollable offset of the nearest
/// ancestor `UIScrollView` once, then calls `onComplete`.
///
/// Always keep this view in the content (don't add/remove conditionally — that would
/// trigger a layout recalculation that resets `contentOffset`). Pass `nil` when no
/// restore is needed; the view becomes a no-op.
///
/// ```swift
/// // In the ScrollView content (unconditionally):
/// ScrollOffsetRestorer(targetOffset: restoreOffset) { restoreOffset = nil }
///     .frame(width: 0, height: 0)
/// ```
struct ScrollOffsetRestorer: UIViewRepresentable {
    /// Desired `contentOffset.y`. Pass `nil` to do nothing.
    let targetOffset: CGFloat?
    let onComplete: () -> Void

    final class Coordinator {
        /// The offset a restore is already scheduled for: every SwiftUI update calls
        /// `updateUIView`, and each scheduling another restore pulled the scroll back
        /// while the user scrolled.
        var scheduledOffset: CGFloat?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIView {
        UIView()
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        guard let offset = targetOffset else {
            context.coordinator.scheduledOffset = nil
            return
        }
        guard context.coordinator.scheduledOffset != offset else { return }
        context.coordinator.scheduledOffset = offset
        // Defer past the current SwiftUI layout commit AND any UIKit navigation
        // pop animation, so contentSize is finalised and contentOffset is stable.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak uiView] in
            var current: UIView? = uiView?.superview
            while let view = current {
                if let sv = view as? UIScrollView {
                    // With a VStack (all items rendered) contentSize is already full;
                    // no clamping needed — but guard against negative offset.
                    let y = max(offset, 0)
                    sv.setContentOffset(CGPoint(x: 0, y: y), animated: false)
                    self.onComplete()
                    return
                }
                current = view.superview
            }
        }
    }
}
