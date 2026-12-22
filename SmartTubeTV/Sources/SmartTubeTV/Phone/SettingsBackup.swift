import SmartTubeCore

/// The file the phone page saves the settings in, and restores them from.
struct SettingsBackup: Codable {
    /// Under a name of its own: `AppSettings` reads any JSON, so another file would reset everything.
    let smartTubeSettings: AppSettings

    init(_ settings: AppSettings) {
        var settings = settings
        settings.settingsPINHash = nil
        smartTubeSettings = settings
    }

    /// The PIN and the phone page stay as they are: the file is no way around the one, and restoring it
    /// must not close the other.
    @MainActor func restore(to store: SettingsStore) {
        var settings = smartTubeSettings
        settings.settingsPINHash = store.settings.settingsPINHash
        settings.phonePageEnabled = store.settings.phonePageEnabled
        store.settings = settings
    }
}
