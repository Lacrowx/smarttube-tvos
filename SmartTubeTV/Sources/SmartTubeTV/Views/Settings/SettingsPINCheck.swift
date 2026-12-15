import SmartTubeCore

/// Checks a typed settings PIN. Wrong guesses count for the app's life, so leaving Settings and
/// coming back doesn't reset the lockout.
@MainActor
enum SettingsPINCheck {
    private static var limiter = SettingsPINAttemptLimiter()

    /// nil when `pin` matches `expectedHash`, otherwise the message to show.
    static func error(for pin: String, expectedHash: String?) -> String? {
        guard !limiter.isLockedOut() else {
            return String(localized: "Too many wrong PINs. Try again later.")
        }
        guard SettingsPINHasher.hash(pin) == expectedHash else {
            limiter.recordFailure()
            return String(localized: "Incorrect PIN")
        }
        limiter.recordSuccess()
        return nil
    }
}
