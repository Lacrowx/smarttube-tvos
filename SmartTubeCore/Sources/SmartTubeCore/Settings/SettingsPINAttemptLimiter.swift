import Foundation

/// Slows down guessing the settings PIN: after `freeAttempts` wrong PINs, every further wrong PIN
/// locks the keypad for twice as long as the one before, up to `maxLockout`.
public struct SettingsPINAttemptLimiter: Sendable {
    public static let freeAttempts = 5
    public static let firstLockout: TimeInterval = 30
    public static let maxLockout: TimeInterval = 15 * 60

    private var failures = 0
    private var lockedUntil = Date.distantPast

    public init() {}

    public func isLockedOut(at now: Date = Date()) -> Bool {
        now < lockedUntil
    }

    public mutating func recordFailure(at now: Date = Date()) {
        failures += 1
        let excess = failures - Self.freeAttempts
        guard excess >= 0 else { return }
        let lockout = Self.firstLockout * pow(2, Double(min(excess, 10)))
        lockedUntil = now.addingTimeInterval(min(lockout, Self.maxLockout))
    }

    public mutating func recordSuccess() {
        failures = 0
        lockedUntil = .distantPast
    }
}
