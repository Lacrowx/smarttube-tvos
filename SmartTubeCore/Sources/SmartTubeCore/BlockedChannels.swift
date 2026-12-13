import Foundation

// MARK: - Blocked channels
//
// "Don't Recommend Channel" keeps the channel in `AppSettings.blockedChannels` (Settings › Home &
// Feeds › Blocked Channels). Home, the Library feeds and Search leave its videos out on every
// load, signed in or out.

extension Sequence where Element == Video {
    /// The videos not from one of `channelIDs`. Videos without a channel ID stay.
    public func excludingChannels(_ channelIDs: Set<String>) -> [Video] {
        guard !channelIDs.isEmpty else { return Array(self) }
        return filter { video in video.channelId.map { !channelIDs.contains($0) } ?? true }
    }
}
