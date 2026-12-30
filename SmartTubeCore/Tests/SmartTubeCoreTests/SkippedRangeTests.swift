import Testing

@testable import SmartTubeCore

@Suite("What a skip can be undone to")
struct SkippedRangeTests {
    private func sponsor(_ start: Double, _ end: Double) -> SponsorSegment {
        SponsorSegment(start: start, end: end, category: .sponsor)
    }

    @Test("Segments skipped one after the other are gone back to together")
    func touchingSegmentsMerge() {
        let first = SkippedRange(sponsor(10, 30), resumedAt: 30, after: nil)
        let both = SkippedRange(sponsor(25, 40), resumedAt: 40, after: first)
        #expect(both.start == 10)
        #expect(both.end == 40)
        #expect(both.resumedAt == 40)
    }

    @Test("A segment elsewhere in the video starts over")
    func distantSegmentsStayApart() {
        let first = SkippedRange(sponsor(20, 30), resumedAt: 30, after: nil)
        #expect(SkippedRange(sponsor(35, 40), resumedAt: 40, after: first).start == 35)
        #expect(SkippedRange(sponsor(0, 5), resumedAt: 5, after: first).end == 5)
    }

    @Test("Only segments that overlap what was gone back to play again")
    func returnedToPlays() {
        var settings = AppSettings()
        settings.sponsorBlockEnabled = true
        settings.sponsorBlockActions = [.sponsor: .skip]
        let returned = sponsor(10, 30)
        let later = sponsor(50, 60)
        func decision(at time: Double) -> SponsorSkipDecision {
            SponsorBlockDecisionEngine.decide(
                at: time, segments: [returned, later], settings: settings,
                returnedTo: [SkippedRange(returned, resumedAt: 30, after: nil)],
                isSkipInProgress: false, duration: 100)
        }
        #expect(decision(at: 10) == .showToast(returned))
        #expect(decision(at: 50) == .skip(to: 60, segment: later))
    }
}
