import SmartTubeCore
import SwiftUI

extension EnvironmentValues {
    /// The Apple TV's own choice; `colorScheme` is the app's, which the Theme setting overrides.
    @Entry var systemColorScheme: ColorScheme?
}

extension AppSettings.ThemeName {
    /// The color scheme to force, or nil to follow the system.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .system: "System"
        case .dark: "Dark"
        case .light: "Light"
        }
    }
}
