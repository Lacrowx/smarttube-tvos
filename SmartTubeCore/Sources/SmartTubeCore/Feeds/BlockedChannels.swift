import Foundation

// MARK: - Blocked channels
//
// "Don't Recommend Channel" keeps the channel in `AppSettings.blockedChannels` (Settings › Home &
// Feeds › Blocked Channels). Home, the Library feeds and Search leave its videos out on every
// load, signed in or out.

extension AppSettings {
    /// What the feeds match `blockedChannels` by: the channel IDs, the names of channels blocked
    /// by @handle (some feeds used to give the handle where they now give the ID), and every name
    /// for the videos that don't tell their channel's ID.
    var blockedChannelMatches: Set<String> {
        let handleNames = blockedChannels.filter { $0.key.hasPrefix("@") && !$0.value.isEmpty }.values
        let names = blockedChannels.values.filter { !$0.isEmpty }.map(Video.matchWithoutChannelID)
        return Set(blockedChannels.keys).union(handleNames).union(names)
    }
}

extension Video {
    /// Whether the video is from one of `channels` (`AppSettings.blockedChannelMatches`). Without a
    /// channel ID (the signed-in Home's videos) only its channel's name tells.
    func isFromChannel(in channels: Set<String>) -> Bool {
        guard let channelId else { return channels.contains(Self.matchWithoutChannelID(channelTitle)) }
        return channels.contains(channelId) || channels.contains(channelTitle)
    }

    /// A channel's name among the matches, kept apart from the IDs and the @handles' names: two
    /// channels can have one name, so it only counts for a video without an ID.
    fileprivate static func matchWithoutChannelID(_ channelTitle: String) -> String { "name:" + channelTitle }
}

extension Sequence where Element == Video {
    /// The videos not from one of `channelIDs` (`AppSettings.blockedChannelMatches`).
    public func excludingChannels(_ channelIDs: Set<String>) -> [Video] {
        guard !channelIDs.isEmpty else { return Array(self) }
        return filter { !$0.isFromChannel(in: channelIDs) }
    }
}
