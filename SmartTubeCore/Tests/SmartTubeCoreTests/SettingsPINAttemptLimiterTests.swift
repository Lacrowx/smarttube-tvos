import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Settings PIN attempt limiter")
struct SettingsPINAttemptLimiterTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    @Test("The first wrong PINs don't lock the keypad")
    func freeAttempts() {
        var limiter = SettingsPINAttemptLimiter()
        for _ in 1..<SettingsPINAttemptLimiter.freeAttempts {
            limiter.recordFailure(at: start)
        }
        #expect(!limiter.isLockedOut(at: start))
    }

    @Test("Each wrong PIN past the free ones doubles the lockout, up to the cap")
    func growingLockout() {
        var limiter = SettingsPINAttemptLimiter()
        for _ in 0..<SettingsPINAttemptLimiter.freeAttempts {
            limiter.recordFailure(at: start)
        }
        let first = SettingsPINAttemptLimiter.firstLockout
        #expect(limiter.isLockedOut(at: start.addingTimeInterval(first - 1)))
        #expect(!limiter.isLockedOut(at: start.addingTimeInterval(first)))

        limiter.recordFailure(at: start)
        #expect(limiter.isLockedOut(at: start.addingTimeInterval(2 * first - 1)))
        #expect(!limiter.isLockedOut(at: start.addingTimeInterval(2 * first)))

        for _ in 0..<20 {
            limiter.recordFailure(at: start)
        }
        let cap = SettingsPINAttemptLimiter.maxLockout
        #expect(limiter.isLockedOut(at: start.addingTimeInterval(cap - 1)))
        #expect(!limiter.isLockedOut(at: start.addingTimeInterval(cap)))
    }

    @Test("A correct PIN resets the count")
    func successResets() {
        var limiter = SettingsPINAttemptLimiter()
        for _ in 0..<SettingsPINAttemptLimiter.freeAttempts {
            limiter.recordFailure(at: start)
        }
        limiter.recordSuccess()
        #expect(!limiter.isLockedOut(at: start))
        limiter.recordFailure(at: start)
        #expect(!limiter.isLockedOut(at: start))
    }
}
