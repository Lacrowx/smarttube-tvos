import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - TimeFormattingTests

@Suite("Time Formatting")
struct TimeFormattingTests {

    @Test("Zero seconds formats as 0:00")
    func zeroSeconds() {
        #expect(formatDuration(0) == "0:00")
    }

    @Test("Negative value is clamped to 0:00")
    func negativeClampedToZero() {
        #expect(formatDuration(-10) == "0:00")
    }

    @Test("Exactly one minute formats as 1:00")
    func exactlyOneMinute() {
        #expect(formatDuration(60) == "1:00")
    }

    @Test("59 minutes 59 seconds has no hours component")
    func hoursThreshold() {
        #expect(formatDuration(3599) == "59:59")
    }

    @Test("Exactly one hour shows H:MM:SS")
    func exactlyOneHour() {
        #expect(formatDuration(3600) == "1:00:00")
    }

    @Test("Large value 23:59:59 formats correctly")
    func largeValue() {
        #expect(formatDuration(86399) == "23:59:59")
    }

    @Test("Single digit seconds are zero-padded")
    func singleDigitSecondsPadded() {
        #expect(formatDuration(65) == "1:05")
    }

    @Test("Single digit minutes in hour format are zero-padded")
    func singleDigitMinuteInHourFormat() {
        #expect(formatDuration(3661) == "1:01:01")
    }
}
