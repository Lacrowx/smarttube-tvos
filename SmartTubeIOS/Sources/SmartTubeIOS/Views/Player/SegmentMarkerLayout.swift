import Foundation
import SmartTubeIOSCore

/// One SponsorBlock segment's place on a progress bar, as fractions (0...1) of the video's length.
struct SegmentMarkerSpan: Equatable, Sendable {
    var start: Double
    var end: Double
    var category: SponsorSegment.Category
}

enum SegmentMarkerLayout {
    /// Where `segments` sit on the bar of a video `duration` seconds long, in playback order.
    /// Empty while the length is unknown (or for a live stream). Segments are clamped to the bar;
    /// one that starts past the end is dropped. A highlight has no length and keeps its point.
    static func spans(for segments: [SponsorSegment], duration: TimeInterval) -> [SegmentMarkerSpan] {
        guard duration > 0, duration.isFinite else { return [] }
        return segments.sorted { $0.start < $1.start }.compactMap { segment in
            guard segment.start < duration else { return nil }
            let start = min(max(segment.start / duration, 0), 1)
            let end = min(max(segment.end / duration, start), 1)
            return SegmentMarkerSpan(start: start, end: end, category: segment.category)
        }
    }
}
