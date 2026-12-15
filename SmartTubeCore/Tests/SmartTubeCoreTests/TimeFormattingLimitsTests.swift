import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Time Formatting — values a stream can report")
struct TimeFormattingLimitsTests {

    @Test("NaN, infinity and huge values format instead of trapping")
    func nonFiniteAndHugeValues() {
        #expect(formatDuration(.nan) == "0:00")
        #expect(formatDuration(.infinity) == "0:00")
        #expect(formatDuration(-.infinity) == "0:00")
        #expect(formatDuration(1e300) == formatDuration(1_000_000_000))
    }
}
