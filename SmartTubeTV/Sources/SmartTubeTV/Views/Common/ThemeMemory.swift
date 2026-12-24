import SmartTubeCore
import SwiftUI

// MARK: - ThemeMemory

/// The way back to the Apple TV's own appearance. tvOS keeps showing the app in the last theme it asked for
/// once the app has no wish any more, and then nothing says what the Apple TV itself uses. So that is
/// remembered, and asked for until it shows.
struct ThemeMemory {
    private(set) var systemScheme: ColorScheme?
    /// What the app asks for although the theme is System.
    private(set) var restoring: ColorScheme?

    /// The first report comes before the app's theme applies.
    mutating func appShows(_ scheme: ColorScheme?, theme: AppSettings.ThemeName) {
        if scheme == restoring {
            restoring = nil
        } else if systemScheme == nil || (theme == .system && restoring == nil) {
            systemScheme = scheme
        }
    }

    mutating func themeChanged(from old: AppSettings.ThemeName, to new: AppSettings.ThemeName) {
        restoring = new == .system && old.colorScheme != systemScheme ? systemScheme : nil
    }
}

// MARK: - AppearanceReader

/// Reports the appearance the app shows, which is the Apple TV's unless the app asks for another.
struct AppearanceReader: UIViewRepresentable {
    let onChange: (ColorScheme?) -> Void

    func makeUIView(context: Context) -> ReaderView { ReaderView(onChange: onChange) }

    func updateUIView(_ view: ReaderView, context: Context) {}

    final class ReaderView: UIView {
        private let onChange: (ColorScheme?) -> Void
        private var registration: (scene: UIWindowScene, token: any UITraitChangeRegistration)?

        init(onChange: @escaping (ColorScheme?) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not from a storyboard") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let registration { registration.scene.unregisterForTraitChanges(registration.token) }
            registration = window?.windowScene.map { scene in
                let style: [UITrait] = [UITraitUserInterfaceStyle.self]
                let token = scene.registerForTraitChanges(style) { [weak self] (scene: UIWindowScene, _) in
                    self?.report(scene)
                }
                report(scene)
                return (scene, token)
            }
        }

        private func report(_ scene: UIWindowScene) {
            let scheme = ColorScheme(scene.traitCollection.userInterfaceStyle)
            // Not while SwiftUI updates its views.
            Task { onChange(scheme) }
        }
    }
}
