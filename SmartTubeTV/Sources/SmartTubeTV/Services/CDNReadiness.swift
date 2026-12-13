import Foundation
import SmartTubeCore
import os

private let readinessLog = Logger(subsystem: appSubsystem, category: "CDNReadiness")

/// Whether YouTube's CDN serves a freshly signed stream URL. Observed: right after the
/// `/player` response the CDN still answers 403 for about 1.5 s, then 200.
enum CDNReadiness {

    /// The user agent the checks are sent with.
    private static let userAgent = InnerTubeClients.WebSafari.userAgent

    private static let session = URLSession(configuration: .ephemeral)
    private static let requestTimeout: TimeInterval = 15

    /// Requests the first bytes of `url` until the CDN serves them (2xx), refuses them for
    /// another reason than a 403 or a passing network error, or the deadline is near;
    /// returns the last HTTP status (0 for none).
    static func waitUntilServed(_ url: URL) async -> Int {
        var attempts = 0
        let status = await FreshURLRetry.run(deadline: PlaybackTuning.cdnReadinessDeadline) { remaining in
            attempts += 1
            let answer = await check(
                url, timeout: FreshURLRetry.requestTimeout(remaining: remaining, cap: requestTimeout))
            let served = (200..<300).contains(answer.status ?? 0)
            return (
                answer.status ?? 0, !served && FreshURLRetry.isRetryable(status: answer.status, error: answer.error)
            )
        }
        if (200..<300).contains(status) {
            readinessLog.notice("served after \(attempts) attempt(s)")
        } else {
            readinessLog.error("still refused after \(attempts) attempt(s): HTTP \(status)")
        }
        return status
    }

    /// One check (no waiting) whether the CDN serves `url`.
    static func isServed(_ url: URL) async -> Bool {
        (200..<300).contains(await check(url, timeout: requestTimeout).status ?? 0)
    }

    private static func check(_ url: URL, timeout: TimeInterval) async -> (status: Int?, error: (any Error)?) {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        do {
            let (_, response) = try await session.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode, nil)
        } catch {
            return (nil, error)
        }
    }
}
