import Foundation

/// What was skipped, by itself or with the Skip button, and the viewer can go back to: one segment, or several
/// that touch and were skipped one after the other.
public struct SkippedRange: Equatable, Sendable {
    public private(set) var start: TimeInterval
    public private(set) var end: TimeInterval
    /// Where playback went on.
    public let resumedAt: TimeInterval
    /// The skip ended the video: playback stopped instead of going on.
    public let endedVideo: Bool

    /// Segments this close together count as touching, as playback stops for less than that between them.
    private static let largestGap: TimeInterval = 1

    /// `previous` is the last skip, which this one may continue.
    public init(
        _ segment: SponsorSegment, resumedAt: TimeInterval, endedVideo: Bool = false, after previous: SkippedRange?
    ) {
        start = segment.start
        end = segment.end
        self.resumedAt = resumedAt
        self.endedVideo = endedVideo
        if let previous, segment.start <= previous.end + Self.largestGap, segment.end >= previous.start {
            start = min(start, previous.start)
            end = max(end, previous.end)
        }
    }

    public func overlaps(_ segment: SponsorSegment) -> Bool {
        segment.start < end && segment.end > start
    }

    /// Whether playback at `time` is still within `duration` of where it went on, or has yet to
    /// leave what a skip to the end of the video covered.
    public func isRecent(at time: TimeInterval, for duration: TimeInterval) -> Bool {
        if endedVideo || resumedAt < start, time >= start, time <= end { return true }
        // A seek can land a little early.
        return time >= resumedAt - 1 && time < resumedAt + duration
    }
}
