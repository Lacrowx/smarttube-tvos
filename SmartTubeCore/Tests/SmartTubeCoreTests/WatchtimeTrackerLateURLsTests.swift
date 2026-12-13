import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - WatchtimeTrackerLateURLsTests
//
// The first checkpoint can come before the account-bound tracking URLs (they arrive with
// the second loading phase). That checkpoint used to open the watch record anyway: its
// playback-start ping was skipped for lack of ei/vm/of, and YouTube ignores the later
// watchtime pings of a record that never started.

private final class StatsRecordingURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var urls: [URL] = []

    static func reset() { lock.withLock { urls = [] } }
    static func pings(_ endpoint: String) -> [URL] {
        lock.withLock { urls.filter { $0.path.hasSuffix("/api/stats/\(endpoint)") } }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)
        else { return }
        Self.lock.withLock { Self.urls.append(url) }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
@Suite("WatchtimeTracker with late tracking URLs", .serialized)
struct WatchtimeTrackerLateURLsTests {

    @Test("a checkpoint before the tracking URLs arrive leaves the playback start for later")
    func playbackStartWaitsForURLs() async {
        StatsRecordingURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StatsRecordingURLProtocol.self]
        let api = InnerTubeAPI(authToken: "fake-token", session: URLSession(configuration: config))
        let tracker = WatchtimeTracker(api: api)
        _ = tracker.transition(to: "lateurls-\(UUID().uuidString)", cpn: "cpn", flushPosition: 0, flushDuration: 0)

        await tracker.checkpoint(position: 2, duration: 600)  // no URLs yet

        let bound = URL(string: "https://s.youtube.com/api/stats/watchtime?ei=E&vm=V&of=O")!
        tracker.setTrackingURLs(PlaybackTrackingURLs(playbackURL: bound, watchtimeURL: bound))
        await tracker.checkpoint(position: 40, duration: 600)

        let starts = StatsRecordingURLProtocol.pings("playback")
        #expect(starts.count == 1, "The playback start must be sent once the URLs are there")
        let watched = StatsRecordingURLProtocol.pings("watchtime").compactMap { url in
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "st" }?.value
        }
        #expect(watched == ["0.000"], "The interval must still start at the beginning of the video")
    }
}
