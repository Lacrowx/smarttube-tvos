import SmartTubeCore

/// The file the phone page saves the settings in, and restores them from.
struct SettingsBackup: Codable {
    /// Under a name of its own: `AppSettings` reads any JSON, so another file would reset everything.
    let smartTubeSettings: AppSettings
    /// Those followed without an account. nil in files from before they were saved.
    let followedChannels: [LocalChannel]?

    init(_ settings: AppSettings, followedChannels: [LocalChannel]) {
        var settings = settings
        settings.settingsPINHash = nil
        smartTubeSettings = settings
        self.followedChannels = followedChannels
    }

    /// The PIN and the phone page stay as they are: the file is no way around the one, and restoring it
    /// must not close the other. Channels followed since the file was saved stay too.
    @MainActor func restore(to store: SettingsStore, _ localSubscriptions: LocalSubscriptionStore) async {
        var settings = smartTubeSettings
        settings.settingsPINHash = store.settings.settingsPINHash
        settings.phonePageEnabled = store.settings.phonePageEnabled
        store.settings = settings
        await localSubscriptions.follow(followedChannels ?? [])
    }
}
