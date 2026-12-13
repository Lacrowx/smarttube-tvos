import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - SignatureTimestampFetchTests
//
// The player's signature timestamp comes from YouTube's homepage. The download is large,
// so it is asked for like a browser, a failed answer is not parsed, and after a failure
// the page is not downloaded again for a few minutes.

private final class HomepageURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var status = 200
    nonisolated(unsafe) private static var userAgents: [String?] = []

    static func reset(status: Int) {
        lock.withLock {
            self.status = status
            userAgents = []
        }
    }
    static func recordedUserAgents() -> [String?] { lock.withLock { userAgents } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let status: Int = Self.lock.withLock {
            Self.userAgents.append(request.value(forHTTPHeaderField: "User-Agent"))
            return Self.status
        }
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"<script>ytcfg.set({"STS":20437});</script>"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("Signature timestamp fetch", .serialized)
struct SignatureTimestampFetchTests {

    private func makeAPI() -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [HomepageURLProtocol.self]
        return InnerTubeAPI(authToken: nil, session: URLSession(configuration: config))
    }

    @Test("the homepage is asked for with a browser user agent")
    func sendsBrowserUserAgent() async {
        HomepageURLProtocol.reset(status: 200)
        let sts = await makeAPI().fetchSignatureTimestampIfNeeded()
        #expect(sts == 20437)
        #expect(HomepageURLProtocol.recordedUserAgents().first??.hasPrefix("Mozilla/5.0") == true)
    }

    @Test("an error page is not parsed, and the homepage is not fetched again right after")
    func failureIsRemembered() async {
        HomepageURLProtocol.reset(status: 503)
        let api = makeAPI()
        #expect(await api.fetchSignatureTimestampIfNeeded() == nil)
        #expect(await api.fetchSignatureTimestampIfNeeded() == nil)
        #expect(HomepageURLProtocol.recordedUserAgents().count == 1)
    }
}
