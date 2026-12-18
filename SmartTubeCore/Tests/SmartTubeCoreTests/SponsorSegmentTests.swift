import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - SponsorSegmentTests

@Suite("Sponsor Segment")
struct SponsorSegmentTests {

    @Test func segmentInRange() {
        let seg = SponsorSegment(start: 30.0, end: 60.0, category: .sponsor)
        #expect(45.0 >= seg.start && 45.0 < seg.end)
        #expect(!(25.0 >= seg.start && 25.0 < seg.end))
    }

    @Test func allCategoryRawValuesUnique() {
        let raws = SponsorSegment.Category.allCases.map { $0.rawValue }
        #expect(Set(raws).count == raws.count)
    }
}
