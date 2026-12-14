import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - PreloadCacheAppAPITests
//
// After `configure(api:)` the preload cache prefetches through the app's InnerTubeAPI: its
// token goes out, a 401 gets the app's token refresh, and `setAuthToken` no longer touches it.

private final class AuthStubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var seenAuthorizations: [String] = []

    static func reset() { lock.withLock { seenAuthorizations = [] } }
    static func authorizations() -> [String] { lock.withLock { seenAuthorizations } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /// `/next` with the expired token answers 401; everything else answers 500 (no data needed).
    override func startLoading() {
        guard let url = request.url else { return }
        let auth = request.value(forHTTPHeaderField: "Authorization")
        if let auth { Self.lock.withLock { Self.seenAuthorizations.append(auth) } }
        let status = url.path.hasSuffix("/next") && auth == "Bearer expired" ? 401 : 500
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("VideoPreloadCache uses the app's InnerTubeAPI", .serialized)
struct PreloadCacheAppAPITests {

    private func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AuthStubURLProtocol.self]
        return URLSession(configuration: config)
    }

    /// The disk cache's folder for one test; the test removes it when it ends.
    private func makeFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    @Test("prefetch sends the app API's token and retries a 401 with its refreshed token")
    func prefetchUsesAppAPIRefresher() async {
        AuthStubURLProtocol.reset()
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = VideoPreloadCache(
            api: InnerTubeAPI(authToken: nil, session: session()),
            sponsorBlock: SponsorBlockService(session: session()),
            deArrow: DeArrowService(session: session()),
            disk: VideoDiskCache(cacheDir: folder),
            monitorsNetworkPath: false
        )
        let appAPI = InnerTubeAPI(authToken: "expired", session: session())
        await appAPI.setTokenRefresher { "refreshed" }
        await cache.configure(api: appAPI)

        await cache.prefetch(
            videoId: "appApiVid", sponsorCategories: [], authToken: "expired", deArrowEnabled: false,
            priority: .immediate)
        await cache.prefetchTask(for: "appApiVid")?.value

        let seen = AuthStubURLProtocol.authorizations()
        #expect(seen.contains("Bearer expired"))
        #expect(seen.contains("Bearer refreshed"))
        #expect(await appAPI.authToken == "refreshed")
    }

    @Test("setAuthToken leaves the app's API alone once configured")
    func setAuthTokenIgnoredAfterConfigure() async {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = VideoPreloadCache(
            api: InnerTubeAPI(authToken: nil, session: session()),
            disk: VideoDiskCache(cacheDir: folder),
            monitorsNetworkPath: false
        )
        let appAPI = InnerTubeAPI(authToken: "app-token", session: session())
        await cache.configure(api: appAPI)

        await cache.setAuthToken(nil)

        #expect(await appAPI.authToken == "app-token")
    }
}
