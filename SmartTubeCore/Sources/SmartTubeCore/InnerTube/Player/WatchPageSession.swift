import Foundation

/// The anonymous YouTube session of a watch page, which the signed-out player requests share. Only
/// visionOS's requests load a new one; the others take what there is.
struct WatchPageSession: Sendable {
    /// So a session YouTube no longer trusts, but doesn't reject either, is not used for ever.
    static let lifetime: TimeInterval = 60 * 60
    /// The same after a bot check, which can be about the session and not the network: at most one
    /// more page from a blocked network in this time.
    static let lifetimeWhenBlocked: TimeInterval = 10 * 60

    let visitorData: String
    var seededAt = Date()
    var wasBlocked = false

    var isFresh: Bool {
        Date().timeIntervalSince(seededAt) < (wasBlocked ? Self.lifetimeWhenBlocked : Self.lifetime)
    }
}
