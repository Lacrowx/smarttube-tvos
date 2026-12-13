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
    private static let readinessAttempts = 8
    private static let readinessInterval: Duration = .milliseconds(750)

    /// Requests the first bytes of `url` until the CDN serves them (2xx) or the attempts run
    /// out; returns the last HTTP status.
    static func waitUntilServed(_ url: URL) async -> Int {
        var status = 0
        for attempt in 1...readinessAttempts {
            status = await statusCode(of: url)
            if (200..<300).contains(status) {
                readinessLog.notice("served after \(attempt) attempt(s)")
                return status
            }
            try? await Task.sleep(for: readinessInterval)
        }
        readinessLog.error("still refused: HTTP \(status)")
        return status
    }

    /// One check (no waiting) whether the CDN serves `url`.
    static func isServed(_ url: URL) async -> Bool {
        (200..<300).contains(await statusCode(of: url))
    }

    private static func statusCode(of url: URL) async -> Int {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        guard let (_, response) = try? await session.data(for: request) else { return 0 }
        return (response as? HTTPURLResponse)?.statusCode ?? 0
    }
}
