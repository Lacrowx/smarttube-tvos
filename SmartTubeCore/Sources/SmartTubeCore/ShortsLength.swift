import Foundation

/// The longest a YouTube Short can be. One definition for every "can this be a Short" check.
public enum ShortsLength {
    public static let max: TimeInterval = 180

    /// Whether `duration` fits a Short; `unknown` is the answer when the length is not known.
    public static func fits(_ duration: TimeInterval?, unknown: Bool) -> Bool {
        duration.map { $0 <= max } ?? unknown
    }
}
