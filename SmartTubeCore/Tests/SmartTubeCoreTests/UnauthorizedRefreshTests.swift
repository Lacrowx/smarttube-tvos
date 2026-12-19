import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - UnauthorizedRefreshTests
//
// A signed-in TV request that comes back 401 (the token expired early or a refresh was
// missed) asks the token refresher for a new token once and retries once.

private final class StatusQueueURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var statuses: [Int] = []
    nonisolated(unsafe) private static var authHeaders: [String?] = []

    static func reset(statuses: [Int]) {
        lock.withLock {
            self.statuses = statuses
            authHeaders = []
        }
    }
    static func recordedAuthHeaders() -> [String?] { lock.withLock { authHeaders } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let status: Int = Self.lock.withLock {
            Self.authHeaders.append(request.value(forHTTPHeaderField: "Authorization"))
            return Self.statuses.isEmpty ? 200 : Self.statuses.removeFirst()
        }
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private actor RefreshCounter {
    private(set) var calls = 0
    func next() -> String? {
        calls += 1
        return "fresh-token"
    }
}

extension InnerTubeAPI {
    /// `send`'s dictionary is not Sendable; tests only need to know the call returned.
    fileprivate func postBrowseTV() async throws {
        _ = try await send(profile: .tv, endpoint: "browse", body: [:]).count
    }
}

@Suite("401 on a signed-in request refreshes once", .serialized)
struct UnauthorizedRefreshTests {

    private func makeAPI(token: String?) -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StatusQueueURLProtocol.self]
        return InnerTubeAPI(authToken: token, session: URLSession(configuration: config))
    }

    @Test("a 401 refreshes the token and retries with the new one")
    func refreshesAndRetries() async throws {
        StatusQueueURLProtocol.reset(statuses: [401, 200])
        let counter = RefreshCounter()
        let api = makeAPI(token: "stale-token")
        await api.setTokenRefresher { _ in await counter.next() }

        try await api.postBrowseTV()

        #expect(await counter.calls == 1)
        #expect(StatusQueueURLProtocol.recordedAuthHeaders() == ["Bearer stale-token", "Bearer fresh-token"])
    }

    @Test("a second 401 is thrown without another refresh")
    func secondUnauthorizedIsThrown() async {
        StatusQueueURLProtocol.reset(statuses: [401, 401, 401])
        let counter = RefreshCounter()
        let api = makeAPI(token: "stale-token")
        await api.setTokenRefresher { _ in await counter.next() }

        await #expect(throws: APIError.self) {
            try await api.postBrowseTV()
        }
        #expect(await counter.calls == 1)
        #expect(StatusQueueURLProtocol.recordedAuthHeaders().count == 2)
    }

    @Test("signed out, a TV request isn't sent and asks for no refresh")
    func signedOutRequestDoesNotRefresh() async {
        StatusQueueURLProtocol.reset(statuses: [401])
        let counter = RefreshCounter()
        let api = makeAPI(token: nil)
        await api.setTokenRefresher { _ in await counter.next() }

        await #expect(throws: APIError.self) {
            try await api.postBrowseTV()
        }
        #expect(await counter.calls == 0)
        #expect(StatusQueueURLProtocol.recordedAuthHeaders().isEmpty)
    }

    @Test("an account changed while the token refreshes stays changed", arguments: [nil, "other-account"] as [String?])
    func accountChangesDuringRefresh(newToken: String?) async {
        StatusQueueURLProtocol.reset(statuses: [401])
        let api = makeAPI(token: "stale-token")
        await api.setTokenRefresher { [weak api] _ in
            await api?.setAuthToken(newToken)
            return "fresh-token"
        }

        await #expect(throws: APIError.self) {
            try await api.postBrowseTV()
        }
        #expect(await api.authToken == newToken)
        #expect(StatusQueueURLProtocol.recordedAuthHeaders() == ["Bearer stale-token"])
    }

    @Test("a watch-history ping refreshes and retries too")
    func pingRefreshesAndRetries() async throws {
        StatusQueueURLProtocol.reset(statuses: [401, 200])
        let counter = RefreshCounter()
        let api = makeAPI(token: "stale-token")
        await api.setTokenRefresher { _ in await counter.next() }
        let url = try #require(URL(string: "https://s.youtube.com/api/stats/watchtime?ei=e&vm=v&of=o"))

        await api.reportWatchtime(
            videoId: "vid", cpn: "cpn", trackingURLs: PlaybackTrackingURLs(playbackURL: url, watchtimeURL: url),
            lengthSeconds: 100, segmentStart: 0, segmentEnd: 10)

        #expect(await counter.calls == 1)
        #expect(StatusQueueURLProtocol.recordedAuthHeaders() == ["Bearer stale-token", "Bearer fresh-token"])
    }

    @Test("the signed-in Samsung TV /player refreshes and retries too")
    func samsungPlayerRefreshesAndRetries() async {
        StatusQueueURLProtocol.reset(statuses: [401, 200])
        let counter = RefreshCounter()
        let api = makeAPI(token: "stale-token")
        await api.setTokenRefresher { _ in await counter.next() }

        // The stub answers `{}`, which has no streams; only the requests matter here.
        _ = try? await api.fetchPlayerInfo(videoId: "vid", client: .tvSamsung(signatureTimestamp: 20437))

        #expect(await counter.calls == 1)
        #expect(StatusQueueURLProtocol.recordedAuthHeaders() == ["Bearer stale-token", "Bearer fresh-token"])
    }
}
