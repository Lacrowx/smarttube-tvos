import Foundation
import os

private let stsLog = Logger(subsystem: appSubsystem, category: "InnerTube")

extension InnerTubeAPI {

    /// How long a failed homepage download keeps the STS from being fetched again.
    static let signatureTimestampRetryInterval: TimeInterval = 5 * 60

    // MARK: - signatureTimestamp fetch

    /// Returns the current YouTube player `signatureTimestamp` (STS), fetching and
    /// caching it from YouTube's homepage if not already stored or if the cache has
    /// expired (TTL = 1 hour). The STS is required by the TV authenticated player
    /// request to validate the player JS version — YouTube returns
    /// "The page needs to be reloaded" when it is absent or stale.
    /// Returns `nil` silently on network failure so callers can proceed without it; after
    /// a failure the homepage (about 1 MB) is not downloaded again for 5 minutes.
    func fetchSignatureTimestampIfNeeded() async -> Int? {
        if let sts = signatureTimestamp,
            let fetchedAt = signatureTimestampFetchedAt,
            Date().timeIntervalSince(fetchedAt) < 3600
        {
            return sts
        }
        if let failedAt = signatureTimestampFailedAt,
            Date().timeIntervalSince(failedAt) < Self.signatureTimestampRetryInterval
        {
            return nil
        }
        guard let url = URL(string: "https://www.youtube.com/") else { return nil }
        var request = URLRequest(url: url)
        request.setValue(InnerTubeClients.Web.userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                stsLog.error("⚠️ signatureTimestamp: homepage answered HTTP \(status, privacy: .public)")
                signatureTimestampFailedAt = Date()
                return nil
            }
            // "STS" appears at byte ~606 KB in YouTube's homepage — scan the full page.
            let pattern = #""STS"\s*:\s*(\d+)"#
            guard let html = String(data: data, encoding: .utf8),
                let regex = try? NSRegularExpression(pattern: pattern),
                let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                let range = Range(match.range(at: 1), in: html),
                let sts = Int(html[range])
            else {
                stsLog.error("⚠️ signatureTimestamp: pattern not found in homepage response")
                signatureTimestampFailedAt = Date()
                return nil
            }
            signatureTimestamp = sts
            signatureTimestampFetchedAt = Date()
            signatureTimestampFailedAt = nil
            stsLog.notice("Fetched signatureTimestamp (STS): \(sts, privacy: .public)")
            return sts
        } catch {
            stsLog.error("⚠️ signatureTimestamp fetch failed: \(error)")
            signatureTimestampFailedAt = Date()
            return nil
        }
    }
}
