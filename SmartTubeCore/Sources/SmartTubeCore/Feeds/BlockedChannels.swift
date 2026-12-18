import Foundation

// MARK: - Blocked channels
//
// "Don't Recommend Channel" keeps the channel in `AppSettings.blockedChannels` (Settings › Home &
// Feeds › Blocked Channels). Home, the Library feeds and Search leave its videos out on every
// load, signed in or out.

extension AppSettings {
    /// What the feeds match `blockedChannels` by: the channel IDs, and the names of channels
    /// blocked by @handle. Some feeds used to give the handle where they now give the ID.
    var blockedChannelMatches: Set<String> {
        let handleNames = blockedChannels.filter { $0.key.hasPrefix("@") && !$0.value.isEmpty }.values
        return Set(blockedChannels.keys).union(handleNames)
    }
}

extension Video {
    /// Whether the video is from one of `channels` (`AppSettings.blockedChannelMatches`). A video
    /// without a channel ID never is.
    func isFromChannel(in channels: Set<String>) -> Bool {
        guard let channelId else { return false }
        return channels.contains(channelId) || channels.contains(channelTitle)
    }
}

extension Sequence where Element == Video {
    /// The videos not from one of `channelIDs`. Videos without a channel ID stay.
    public func excludingChannels(_ channelIDs: Set<String>) -> [Video] {
        guard !channelIDs.isEmpty else { return Array(self) }
        return filter { !$0.isFromChannel(in: channelIDs) }
    }
}
