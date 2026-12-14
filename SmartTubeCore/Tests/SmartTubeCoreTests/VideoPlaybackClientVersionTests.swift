import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - VideoPlaybackClientVersionTests

@Suite("iOS InnerTube Client Version")
struct VideoPlaybackClientVersionTests {

    /// Must follow the running OS version, not a hardcoded string, or YouTube rejects newer devices.
    @Test func iosClientUserAgentReflectsActualOSVersion() {
        let ua = InnerTubeClients.iOS.userAgent
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let expectedVersionFragment = "\(v.majorVersion)_\(v.minorVersion)"
        #expect(
            ua.contains(expectedVersionFragment),
            "User-Agent '\(ua)' should contain OS version '\(expectedVersionFragment)'")
    }

    @Test func iosClientUserAgentDoesNotContainHardcoded18_3_2() {
        let ua = InnerTubeClients.iOS.userAgent
        #expect(
            !ua.contains("18_3_2"),
            "User-Agent must not contain hardcoded '18_3_2'; found: \(ua)")
    }

    @Test func iosClientOSVersionStringIsCorrectlyFormatted() {
        let versionString = InnerTubeClients.iOS.currentOSVersionString
        #expect(!versionString.contains("."), "Version string must use underscores, not dots")
        #expect(!versionString.contains(" "), "Version string must not contain spaces")
        let parts = versionString.split(separator: "_")
        #expect(parts.count >= 2, "Version string must have at least major_minor parts")
    }
}

// MARK: - InnerTubeAPI network timeout constant (NW-4-FIX)

@Suite("InnerTubeAPI network configuration")
struct InnerTubeAPINetworkConfigTests {

    @Test("NW-4-FIX: requestTimeoutInterval is 30 seconds")
    func requestTimeoutIntervalIs30Seconds() {
        // A 2m48s hang occurred because the OS default (60 s)
        // was too permissive for slow/throttled youtubei.googleapis.com requests.
        // This constant is used directly in URLSessionConfiguration.timeoutIntervalForRequest.
        #expect(
            InnerTubeAPI.requestTimeoutInterval == 30,
            "NW-4-FIX: timeout must be 30 s — do not lower without checking 709b3e91")
    }
}
