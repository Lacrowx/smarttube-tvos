import Foundation

extension Locale {
    /// The language the app's text is shown in, which may not be the device's: numbers next to
    /// that text are formatted to match it.
    public static var appLanguage: Locale {
        Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
    }
}
