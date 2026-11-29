import Foundation

// MARK: - LiveEdgePolicy

/// "Keep up with live": when a live stream drifts too far behind the live edge (after a
/// stall, a pause or slow buffering), jump back close to the edge. Ported from SmartTube for
/// Android's live latency mitigator.
public enum LiveEdgePolicy {
    /// Further behind the live edge than this (seconds) triggers a catch-up.
    public static let maxLag: TimeInterval = 30
    /// A catch-up lands this many seconds before the live edge, so the player has a buffer.
    public static let landingOffset: TimeInterval = 10
    /// At least this long (seconds) between two catch-ups, so a slow connection doesn't loop.
    public static let minInterval: TimeInterval = 60

    /// The position to seek to, or `nil` when no catch-up is needed.
    /// - Parameters:
    ///   - position: current playback position.
    ///   - liveEdge: end of the seekable range.
    ///   - sinceLastCatchUp: seconds since the previous catch-up, `nil` if none yet.
    public static func catchUpTarget(
        position: TimeInterval, liveEdge: TimeInterval, sinceLastCatchUp: TimeInterval?
    ) -> TimeInterval? {
        guard position.isFinite, liveEdge.isFinite, liveEdge > position + maxLag else { return nil }
        if let sinceLastCatchUp, sinceLastCatchUp < minInterval { return nil }
        return max(position, liveEdge - landingOffset)
    }
}
