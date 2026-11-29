#if os(tvOS)
import OSLog
import SmartTubeIOSCore
import SwiftUI
import UIKit

private let reselectLog = Logger(subsystem: appSubsystem, category: "TabReselect")

// MARK: - TVTabReselectDetector
//
// SwiftUI's TabView doesn't report a click on the tab that is already selected (the selection
// binding isn't set again; focus just moves into the content). This watches Select presses on the
// window and calls `onSelectInTabBar` when the press started while focus was in the tab bar.
// Because focusing a tab selects it on tvOS, the selected tab is the one that was clicked.

struct TVTabReselectDetector: UIViewRepresentable {
    let onSelectInTabBar: @MainActor () -> Void

    func makeUIView(context: Context) -> DetectorView {
        let view = DetectorView()
        view.onSelectInTabBar = onSelectInTabBar
        return view
    }

    func updateUIView(_ view: DetectorView, context: Context) {
        view.onSelectInTabBar = onSelectInTabBar
    }

    final class DetectorView: UIView, UIGestureRecognizerDelegate {
        var onSelectInTabBar: (@MainActor () -> Void)?
        private var recognizer: UITapGestureRecognizer?
        private var pressStartedInTabBar = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
            guard let window else { return }
            let tap = UITapGestureRecognizer(target: self, action: #selector(selectPressed))
            tap.allowedPressTypes = [NSNumber(value: UIPress.PressType.select.rawValue)]
            tap.cancelsTouchesInView = false
            tap.delegate = self
            window.addGestureRecognizer(tap)
            recognizer = tap
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
            pressStartedInTabBar = isFocusInTabBar()
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }

        @objc private func selectPressed() {
            guard pressStartedInTabBar else { return }
            pressStartedInTabBar = false
            reselectLog.notice("Select pressed in the tab bar")
            onSelectInTabBar?()
        }

        private func isFocusInTabBar() -> Bool {
            var view = window?.windowScene?.focusSystem?.focusedItem as? UIView
            while let current = view {
                if current is UITabBar { return true }
                view = current.superview
            }
            return false
        }
    }
}
#endif
