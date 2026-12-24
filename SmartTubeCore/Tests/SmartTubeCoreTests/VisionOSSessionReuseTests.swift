import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - VisionOS session reuse
//
// Seeding the VisionOS session downloads YouTube's watch page, so it should happen once and
// be reused for later videos, and again only when YouTube rejects the reused session.

private final class VisionOSStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var watchPageLoads = 0
    nonisolated(unsafe) static var playerRequests = 0
    /// The session each player request came in.
    nonisolated(unsafe) static var visitors: [String?] = []
    /// Player requests to answer with LOGIN_REQUIRED before answering normally again.
    nonisolated(unsafe) static var rejectNextPlayerRequests = 0
    nonisolated(unsafe) static var rejectionReason = "Sign in to confirm"
    nonisolated(unsafe) static var watchPageHasSession = true
    /// Gets what sends the first watch page, instead of it being sent at once.
    nonisolated(unsafe) static var holdFirstPage: ((@escaping @Sendable () -> Void) -> Void)?

    static func reset() {
        watchPageLoads = 0
        playerRequests = 0
        visitors = []
        rejectNextPlayerRequests = 0
        rejectionReason = "Sign in to confirm"
        watchPageHasSession = true
        holdFirstPage = nil
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let body: Data
        let contentType: String
        if url.path == "/watch" {
            Self.watchPageLoads += 1
            let key = Self.watchPageHasSession ? "VISITOR_DATA" : "OTHER"
            body = Data(#"<script>ytcfg.set({"\#(key)":"visitor-\#(Self.watchPageLoads)"});</script>"#.utf8)
            contentType = "text/html"
        } else {
            Self.playerRequests += 1
            Self.visitors.append(request.value(forHTTPHeaderField: "X-Goog-Visitor-Id"))
            let json: [String: Any]
            if Self.rejectNextPlayerRequests > 0 {
                Self.rejectNextPlayerRequests -= 1
                json = ["playabilityStatus": ["status": "LOGIN_REQUIRED", "reason": Self.rejectionReason]]
            } else {
                json = [
                    "playabilityStatus": ["status": "OK"],
                    "streamingData": ["hlsManifestUrl": "https://example.com/master.m3u8"],
                ]
            }
            body = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
            contentType = "application/json"
        }
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": contentType])
        else { return }
        let send: @Sendable () -> Void = {
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: body)
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if url.path == "/watch", let hold = Self.holdFirstPage {
            Self.holdFirstPage = nil
            hold(send)
        } else {
            send()
        }
    }

    override func stopLoading() {}
}

private func makeStubbedAPI() -> InnerTubeAPI {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [VisionOSStubURLProtocol.self]
    return InnerTubeAPI(authToken: nil, session: URLSession(configuration: config))
}

@Suite("VisionOS session reuse", .serialized)
struct VisionOSSessionReuseTests {

    @Test("loads the watch page once for several videos")
    func seedsOnceForSeveralVideos() async throws {
        VisionOSStubURLProtocol.reset()
        let api = makeStubbedAPI()

        _ = try await api.fetchPlayerInfo(videoId: "video-a", client: .visionOS)
        _ = try await api.fetchPlayerInfo(videoId: "video-b", client: .visionOS)

        #expect(VisionOSStubURLProtocol.watchPageLoads == 1)
        #expect(VisionOSStubURLProtocol.playerRequests == 2)
    }

    @Test("a session prepared ahead serves the first video, also while it still loads", arguments: [true, false])
    func preparedSession(isThere: Bool) async throws {
        VisionOSStubURLProtocol.reset()
        let api = makeStubbedAPI()

        async let preparing: Void = api.preparePlayerSession()
        if isThere { await preparing }
        _ = try await api.fetchPlayerInfo(videoId: "video-a", client: .visionOS)
        await preparing
        await api.preparePlayerSession()

        #expect(VisionOSStubURLProtocol.watchPageLoads == 1)
        #expect(VisionOSStubURLProtocol.visitors == ["visitor-1"])
    }

    @Test("reseeds and retries once when YouTube rejects the reused session")
    func reseedsWhenReusedSessionIsRejected() async throws {
        VisionOSStubURLProtocol.reset()
        let api = makeStubbedAPI()
        _ = try await api.fetchPlayerInfo(videoId: "video-a", client: .visionOS)

        VisionOSStubURLProtocol.rejectNextPlayerRequests = 1
        _ = try await api.fetchPlayerInfo(videoId: "video-b", client: .visionOS)

        #expect(VisionOSStubURLProtocol.watchPageLoads == 2)
        #expect(VisionOSStubURLProtocol.playerRequests == 3)
        #expect(await api.currentVisitorData() == "visitor-2")
    }

    @Test("doesn't reseed when the network is bot-checked")
    func keepsSessionWhenNetworkIsBotChecked() async throws {
        VisionOSStubURLProtocol.reset()
        let api = makeStubbedAPI()
        _ = try await api.fetchPlayerInfo(videoId: "video-a", client: .visionOS)

        VisionOSStubURLProtocol.rejectNextPlayerRequests = 2
        VisionOSStubURLProtocol.rejectionReason = "Sign in to confirm you’re not a bot"
        let error = await #expect(throws: APIError.self) {
            try await api.fetchPlayerInfo(videoId: "video-b", client: .visionOS)
        }

        guard case .ipBlocked = error else {
            Issue.record("expected ipBlocked, got \(String(describing: error))")
            return
        }
        #expect(VisionOSStubURLProtocol.watchPageLoads == 1)
        #expect(VisionOSStubURLProtocol.playerRequests == 2)
    }

    @Test("Home's answers leave the player's session alone")
    func keepsSessionAfterHomeAnswer() async throws {
        VisionOSStubURLProtocol.reset()
        let api = makeStubbedAPI()
        _ = try await api.fetchPlayerInfo(videoId: "video-a", client: .visionOS)

        await api.updateVisitorData(
            InnerTubeAPI.responseVisitorData(["responseContext": ["visitorData": "from-browse"]]))
        _ = try await api.fetchPlayerInfo(videoId: "video-b", client: .visionOS)

        #expect(VisionOSStubURLProtocol.watchPageLoads == 1)
        #expect(VisionOSStubURLProtocol.visitors == ["visitor-1", "visitor-1"])
    }

    @Test("an unavailable video doesn't replace a session that works")
    func unavailableVideoKeepsSession() async throws {
        VisionOSStubURLProtocol.reset()
        let api = makeStubbedAPI()
        _ = try await api.fetchPlayerInfo(videoId: "video-a", client: .visionOS)

        VisionOSStubURLProtocol.rejectNextPlayerRequests = 2
        await #expect(throws: APIError.self) {
            try await api.fetchPlayerInfo(videoId: "unavailable", client: .visionOS)
        }
        _ = try await api.fetchPlayerInfo(videoId: "video-b", client: .visionOS)

        #expect(VisionOSStubURLProtocol.visitors == ["visitor-1", "visitor-1", "visitor-2", "visitor-1"])
    }

    @Test("after a bot check a session older than ten minutes is replaced for the next video")
    func replacesBlockedSession() async throws {
        VisionOSStubURLProtocol.reset()
        let api = makeStubbedAPI()
        await api.setPlayerSession(
            WatchPageSession(visitorData: "old", seededAt: Date(timeIntervalSinceNow: -601)))
        VisionOSStubURLProtocol.rejectNextPlayerRequests = 1
        VisionOSStubURLProtocol.rejectionReason = "Sign in to confirm you’re not a bot"
        await #expect(throws: APIError.self) {
            try await api.fetchPlayerInfo(videoId: "video-a", client: .visionOS)
        }

        _ = try await api.fetchPlayerInfo(videoId: "video-b", client: .visionOS)

        #expect(VisionOSStubURLProtocol.visitors == ["old", "visitor-1"])
    }

    @Test("a watch page that gives no session leaves the old one")
    func failedSeedKeepsSession() async throws {
        VisionOSStubURLProtocol.reset()
        VisionOSStubURLProtocol.watchPageHasSession = false
        let api = makeStubbedAPI()
        await api.setPlayerSession(
            WatchPageSession(visitorData: "old", seededAt: Date(timeIntervalSinceNow: -3601)))

        _ = try await api.fetchPlayerInfo(videoId: "video-a", client: .visionOS)

        #expect(VisionOSStubURLProtocol.visitors == ["old"])
    }

    @Test("a refused session isn't asked again when no new one loads")
    func failedReseedThrows() async throws {
        VisionOSStubURLProtocol.reset()
        let api = makeStubbedAPI()
        _ = try await api.fetchPlayerInfo(videoId: "video-a", client: .visionOS)

        VisionOSStubURLProtocol.watchPageHasSession = false
        VisionOSStubURLProtocol.rejectNextPlayerRequests = 1
        await #expect(throws: APIError.self) {
            try await api.fetchPlayerInfo(videoId: "video-b", client: .visionOS)
        }

        #expect(VisionOSStubURLProtocol.visitors == ["visitor-1", "visitor-1"])
    }

    @Test("a network that comes back starts new sessions; the first connection doesn't")
    func reconnectingDropsSessions() async {
        let api = makeStubbedAPI()
        await api.networkPathChanged(isSatisfied: false, hasIPv6: false, hasIPv4: false)
        await api.setPlayerSession(WatchPageSession(visitorData: "old", seededAt: Date()))
        await api.networkPathChanged(isSatisfied: true, hasIPv6: false, hasIPv4: true)
        #expect(await api.playerSession?.visitorData == "old")

        await api.networkPathChanged(isSatisfied: false, hasIPv6: false, hasIPv4: false)
        await api.networkPathChanged(isSatisfied: true, hasIPv6: false, hasIPv4: true)

        #expect(await api.playerSession == nil)
    }

    @Test("a video opened after a network change doesn't wait for the session of the network before")
    func networkChangeWhileLoading() async throws {
        VisionOSStubURLProtocol.reset()
        let api = makeStubbedAPI()
        await api.networkPathChanged(isSatisfied: true, hasIPv6: false, hasIPv4: true)
        let (held, hold) = AsyncStream.makeStream(of: (@Sendable () -> Void).self)
        VisionOSStubURLProtocol.holdFirstPage = { hold.yield($0) }
        let preparing = Task { await api.preparePlayerSession() }
        var sendFirstPage: (@Sendable () -> Void)?
        for await send in held {
            sendFirstPage = send
            break
        }

        await api.networkPathChanged(isSatisfied: true, hasIPv6: false, hasIPv4: true)
        _ = try await api.fetchPlayerInfo(videoId: "video-a", client: .visionOS)
        sendFirstPage?()
        await preparing.value
        _ = try await api.fetchPlayerInfo(videoId: "video-b", client: .visionOS)

        #expect(VisionOSStubURLProtocol.watchPageLoads == 2)
        #expect(VisionOSStubURLProtocol.visitors == ["visitor-2", "visitor-2"])
    }

    @Test("a session older than an hour is replaced")
    func replacesOldSession() async throws {
        VisionOSStubURLProtocol.reset()
        let api = makeStubbedAPI()
        await api.setPlayerSession(
            WatchPageSession(visitorData: "old", seededAt: Date(timeIntervalSinceNow: -3601)))

        _ = try await api.fetchPlayerInfo(videoId: "video-a", client: .visionOS)

        #expect(VisionOSStubURLProtocol.visitors == ["visitor-1"])
    }
}

extension InnerTubeAPI {
    fileprivate func setPlayerSession(_ session: WatchPageSession) { playerSession = session }
}
