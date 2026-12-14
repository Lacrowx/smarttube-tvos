import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - YouTubeHomepageTests
//
// The homepage is downloaded once for the player's version and STS, and shared: the STS of the
// player requests and the `n` solver's script come from the same download.

private final class CountingHomepageURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var count = 0

    static func reset() { lock.withLock { count = 0 } }
    static func downloads() -> Int { lock.withLock { count } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.withLock { Self.count += 1 }
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)
        else { return }
        let html =
            #"<script src="/s/player/b6fad11a/player_ias.vflset/en_US/base.js"></script>"#
            + #"<script>ytcfg.set({"STS":20795});</script>"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(html.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("YouTube homepage player facts", .serialized)
struct YouTubeHomepageTests {

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CountingHomepageURLProtocol.self]
        return URLSession(configuration: config)
    }

    @Test("reads the player version and the STS")
    func parsesFacts() {
        let facts = YouTubeHomepage.parse(#"x /s/player/0123abcd/base.js y "STS" : 20437 z"#)
        #expect(facts.version == "0123abcd")
        #expect(facts.signatureTimestamp == 20437)
        #expect(YouTubeHomepage.parse("nothing").version == nil)
    }

    @Test("the STS and the solver's player version share one download")
    func oneDownloadForBoth() async throws {
        CountingHomepageURLProtocol.reset()
        let api = InnerTubeAPI(authToken: nil, session: makeSession())
        #expect(await api.fetchSignatureTimestampIfNeeded() == 20795)
        #expect(try await api.homepage.playerFacts().version == "b6fad11a")
        #expect(await api.fetchSignatureTimestampIfNeeded() == 20795)
        #expect(CountingHomepageURLProtocol.downloads() == 1)
    }

    @Test("callers at the same time share the download")
    func concurrentCallersShare() async throws {
        CountingHomepageURLProtocol.reset()
        let homepage = YouTubeHomepage(session: makeSession())
        async let first = homepage.playerFacts()
        async let second = homepage.playerFacts()
        let (a, b) = try await (first, second)
        #expect(a.version == b.version)
        #expect(CountingHomepageURLProtocol.downloads() == 1)
    }
}
