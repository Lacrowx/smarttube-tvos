import SmartTubeCore

func playbackSpeedLabel(_ speed: Double) -> String { "\(speed.formatted())×" }

extension AppSettings {
    /// The channels with a remembered speed (channel ID → name, empty while it isn't known).
    var channelsWithSpeed: [String: String] {
        channelPlaybackSpeeds.reduce(into: [:]) { $0[$1.key] = channelPlaybackSpeedNames[$1.key] ?? "" }
    }

    mutating func forgetPlaybackSpeed(ofChannel channelId: String) {
        channelPlaybackSpeeds.removeValue(forKey: channelId)
        channelPlaybackSpeedNames.removeValue(forKey: channelId)
    }
}

extension SettingsStore {
    /// For speeds from before the names were kept, and videos that didn't say their channel's name.
    func fetchMissingSpeedChannelNames(from api: any InnerTubeAPIProtocol) async {
        for channelId in settings.channelPlaybackSpeeds.keys
        where settings.channelPlaybackSpeedNames[channelId] == nil {
            guard let name = try? await api.fetchChannel(channelId: channelId).channel.title, !name.isEmpty,
                settings.channelPlaybackSpeeds[channelId] != nil
            else { continue }
            settings.channelPlaybackSpeedNames[channelId] = name
        }
    }
}
