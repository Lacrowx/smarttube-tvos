import Foundation
import os

private let homepageLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - YouTubeHomepage
//
// YouTube's homepage names the current player script: its version (in the script's path) and
// its signature timestamp (`"STS"`). Player requests send the timestamp, and the `n`/signature
// solver loads that script. Both used to download the page (~0.4–1 MB) on their own; this
// downloads it once an hour for both.

/// What YouTube's homepage says about the current player script.
public struct YouTubePlayerFacts: Sendable {
    /// The script's version, e.g. `b6fad11a` from `/s/player/b6fad11a/`.
    public let version: String?
    /// The `"STS"` the page's config sends with player requests.
    public let signatureTimestamp: Int?
}

public actor YouTubeHomepage {

    /// The app's homepage cache, shared by every InnerTubeAPI and the `n` solver.
    public static let shared = YouTubeHomepage()

    /// Mobile Safari, so youtube.com serves its smaller mobile page, which names the player
    /// script and its STS like the desktop one.
    static let userAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 "
        + "(KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"
    static let lifetime: TimeInterval = 3600

    private let session: URLSession
    private var facts: (value: YouTubePlayerFacts, fetchedAt: Date)?
    /// The download in flight, so callers at the same time share it.
    private var inFlight: Task<YouTubePlayerFacts, any Error>?

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// The current player facts, from a page downloaded less than an hour ago or a new
    /// download. Failures, and pages that don't name the script (a consent page, a captive
    /// portal), are not remembered: each caller decides when to try again.
    public func playerFacts() async throws -> YouTubePlayerFacts {
        if let facts, Date().timeIntervalSince(facts.fetchedAt) < Self.lifetime { return facts.value }
        if let inFlight { return try await inFlight.value }
        let session = session
        let download = Task { try await Self.download(session: session) }
        inFlight = download
        defer { inFlight = nil }
        let value = try await download.value
        if value.version != nil, value.signatureTimestamp != nil { facts = (value, Date()) }
        return value
    }

    /// The consent cookie, so a visitor in the EU gets YouTube's pages instead of the consent page.
    static func setConsentCookie() {
        guard
            let cookie = HTTPCookie(properties: [
                .domain: ".youtube.com",
                .path: "/",
                .name: "SOCS",
                .value: "CAI",
                .secure: true,
                .expires: Date(timeIntervalSinceNow: 365 * 24 * 60 * 60),
            ])
        else { return }
        HTTPCookieStorage.shared.setCookie(cookie)
    }

    private static func download(session: URLSession) async throws -> YouTubePlayerFacts {
        guard let url = URL(string: "https://www.youtube.com/") else { throw URLError(.badURL) }
        setConsentCookie()
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            homepageLog.error("⚠️ homepage answered HTTP \(status, privacy: .public)")
            throw URLError(.badServerResponse)
        }
        let html = String(bytes: data, encoding: .utf8) ?? ""
        let facts = parse(html)
        homepageLog.notice(
            "homepage: player \(facts.version ?? "nil", privacy: .public) sts=\(facts.signatureTimestamp.map(String.init) ?? "nil", privacy: .public)"
        )
        return facts
    }

    /// The player facts named in a homepage.
    static func parse(_ html: String) -> YouTubePlayerFacts {
        YouTubePlayerFacts(
            version: html.firstMatch(of: /\/s\/player\/([a-f0-9]{8})\//).map { String($0.1) },
            signatureTimestamp: html.firstMatch(of: /"STS"\s*:\s*(\d+)/).flatMap { Int($0.1) })
    }
}
