import SmartTubeIOSCore
import Testing

@testable import SmartTubeIOS

@Suite("Segment markers on the progress bar")
struct SegmentMarkerLayoutTests {

    @Test("a segment becomes its share of the video's length")
    func spanIsFractionOfDuration() {
        let spans = SegmentMarkerLayout.spans(
            for: [SponsorSegment(start: 25, end: 50, category: .sponsor)], duration: 100)
        #expect(spans == [SegmentMarkerSpan(start: 0.25, end: 0.5, category: .sponsor)])
    }

    @Test("spans come in playback order")
    func spansAreSorted() {
        let spans = SegmentMarkerLayout.spans(
            for: [
                SponsorSegment(start: 80, end: 100, category: .outro),
                SponsorSegment(start: 0, end: 10, category: .intro),
            ], duration: 100)
        #expect(spans.map(\.category) == [.intro, .outro])
    }

    @Test("a segment running past the end is clamped to the bar")
    func overrunIsClamped() {
        let spans = SegmentMarkerLayout.spans(
            for: [SponsorSegment(start: 90, end: 130, category: .outro)], duration: 100)
        #expect(spans == [SegmentMarkerSpan(start: 0.9, end: 1, category: .outro)])
    }

    @Test("a segment starting after the end is dropped")
    func segmentPastEndIsDropped() {
        let spans = SegmentMarkerLayout.spans(
            for: [SponsorSegment(start: 120, end: 130, category: .sponsor)], duration: 100)
        #expect(spans.isEmpty)
    }

    @Test("a highlight keeps its point")
    func highlightIsAPoint() {
        let spans = SegmentMarkerLayout.spans(
            for: [SponsorSegment(start: 40, end: 40, category: .poiHighlight)], duration: 100)
        #expect(spans == [SegmentMarkerSpan(start: 0.4, end: 0.4, category: .poiHighlight)])
    }

    @Test("no spans while the length is unknown or the video is live", arguments: [0, -1, Double.infinity, .nan])
    func noSpansWithoutDuration(duration: Double) {
        let spans = SegmentMarkerLayout.spans(
            for: [SponsorSegment(start: 1, end: 2, category: .sponsor)], duration: duration)
        #expect(spans.isEmpty)
    }
}
