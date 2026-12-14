import Foundation
import os

private let stsLog = Logger(subsystem: appSubsystem, category: "InnerTube")

extension InnerTubeAPI {

    /// How long a failed homepage download keeps the STS from being fetched again.
    static let signatureTimestampRetryInterval: TimeInterval = 5 * 60

    // MARK: - signatureTimestamp fetch

    /// Returns the current YouTube player `signatureTimestamp` (STS) from YouTube's homepage
    /// (`homepage`, shared with the `n` solver and cached for an hour). Player requests send
    /// the STS to validate the player JS version — YouTube returns "The page needs to be
    /// reloaded" when it is absent or stale.
    /// Returns `nil` silently on network failure so callers can proceed without it; after
    /// a failure the homepage is not downloaded again for 5 minutes.
    func fetchSignatureTimestampIfNeeded() async -> Int? {
        if let failedAt = signatureTimestampFailedAt,
            Date().timeIntervalSince(failedAt) < Self.signatureTimestampRetryInterval
        {
            return nil
        }
        do {
            guard let sts = try await homepage.playerFacts().signatureTimestamp else {
                stsLog.error("⚠️ signatureTimestamp: pattern not found in homepage response")
                signatureTimestampFailedAt = Date()
                return nil
            }
            signatureTimestampFailedAt = nil
            return sts
        } catch {
            stsLog.error("⚠️ signatureTimestamp fetch failed: \(error)")
            signatureTimestampFailedAt = Date()
            return nil
        }
    }
}
