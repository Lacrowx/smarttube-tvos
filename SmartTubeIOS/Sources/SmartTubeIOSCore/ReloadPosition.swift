import Foundation

// MARK: - ReloadPosition

/// Where a video resumes when the player reloads it after a playback error or a stall loop, so
/// the reload continues in place instead of starting over. Ported from SmartTube for Android,
/// which reloads a failed video at its current position.
public enum ReloadPosition {
    /// Positions up to this (seconds) count as "not started yet".
    public static let minimumPosition: TimeInterval = 1

    /// The position the reloaded item seeks to, or `nil` to start from the top.
    /// - Parameters:
    ///   - current: playback position when the error came.
    ///   - pending: a position still waiting to be restored (the saved watch position when the
    ///     first item failed before it was ready).
    ///   - isLive: live streams restart at the live edge, never at an old position.
    public static func resume(current: TimeInterval, pending: TimeInterval?, isLive: Bool) -> TimeInterval? {
        guard !isLive else { return nil }
        if current.isFinite, current > minimumPosition { return current }
        return pending
    }
}
