import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - Stubs: one per address family

private enum PlayerAnswer {
    case botCheck, served, unreachable

    /// Nil when the connection fails.
    var json: [String: Any]? {
        switch self {
        case .unreachable:
            nil
        case .botCheck:
            ["playabilityStatus": ["status": "LOGIN_REQUIRED", "reason": "Sign in to confirm you’re not a bot"]]
        case .served:
            [
                "playabilityStatus": ["status": "OK"],
                "streamingData": [
                    "adaptiveFormats": [
                        [
                            "itag": 401, "url": "https://example.com/401", "width": 3840, "height": 2160,
                            "mimeType": #"video/mp4; codecs="av01.0.12M.08""#, "qualityLabel": "2160p",
                        ]
                    ]
                ],
            ]
        }
    }
}

private class FamilyStubURLProtocol: URLProtocol, @unchecked Sendable {
    class var answer: PlayerAnswer { .served }
    class func record() {}

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.record()
        guard let json = Self.answer.json else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        guard let url = request.url,
            let body = try? JSONSerialization.data(withJSONObject: json),
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class IPv6StubURLProtocol: FamilyStubURLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var answerValue = PlayerAnswer.botCheck
    nonisolated(unsafe) static var requests = 0
    override static var answer: PlayerAnswer { answerValue }
    override static func record() { requests += 1 }
}

private final class IPv4StubURLProtocol: FamilyStubURLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var answerValue = PlayerAnswer.served
    nonisolated(unsafe) static var requests = 0
    override static var answer: PlayerAnswer { answerValue }
    override static func record() { requests += 1 }
}

extension InnerTubeAPI {
    fileprivate func setPathHasIPv6(_ hasIPv6: Bool) { pathHasIPv6 = hasIPv6 }
}

// MARK: - Tests

private func expectBlocked(_ request: () async throws -> PlayerInfo) async {
    let error = await #expect(throws: APIError.self) { try await request() }
    guard case .ipBlocked = error else {
        Issue.record("expected ipBlocked, got \(String(describing: error))")
        return
    }
}

@Suite("Player requests over IPv4 after an IPv6 bot check", .serialized)
struct IPv4FallbackTests {

    private func makeAPI(ipv6: PlayerAnswer, ipv4: PlayerAnswer) -> InnerTubeAPI {
        IPv6StubURLProtocol.answerValue = ipv6
        IPv4StubURLProtocol.answerValue = ipv4
        IPv6StubURLProtocol.requests = 0
        IPv4StubURLProtocol.requests = 0
        func session(_ stub: AnyClass) -> URLSession {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [stub]
            return URLSession(configuration: config)
        }
        return InnerTubeAPI(
            authToken: nil, session: session(IPv6StubURLProtocol.self),
            ipv4Session: session(IPv4StubURLProtocol.self))
    }

    @Test("Bot-checked over IPv6 and served over IPv4: plays, and the next request asks IPv4 first")
    func servedOverIPv4() async throws {
        let api = makeAPI(ipv6: .botCheck, ipv4: .served)

        let info = try await api.fetchPlayerInfo(videoId: "v", client: .iOS)
        #expect(info.formats.first?.url?.absoluteString == "https://example.com/401")
        #expect(IPv6StubURLProtocol.requests == 1)
        #expect(IPv4StubURLProtocol.requests == 1)

        _ = try await api.fetchPlayerInfo(videoId: "v", client: .android)
        #expect(IPv6StubURLProtocol.requests == 1)
        #expect(IPv4StubURLProtocol.requests == 2)
    }

    @Test("Bot-checked over both: the block is reported, and the next request asks IPv6 only")
    func blockedOverBoth() async {
        let api = makeAPI(ipv6: .botCheck, ipv4: .botCheck)

        await expectBlocked { try await api.fetchPlayerInfo(videoId: "v", client: .iOS) }
        #expect(IPv6StubURLProtocol.requests == 1)
        #expect(IPv4StubURLProtocol.requests == 1)

        await expectBlocked { try await api.fetchPlayerInfo(videoId: "v", client: .iOS) }
        #expect(IPv6StubURLProtocol.requests == 2)
        #expect(IPv4StubURLProtocol.requests == 1)
    }

    @Test("Bot-checked over IPv6 and IPv4 unreachable: the block is reported, not the connection error")
    func ipv4Unreachable() async {
        let api = makeAPI(ipv6: .botCheck, ipv4: .unreachable)

        await expectBlocked { try await api.fetchPlayerInfo(videoId: "v", client: .iOS) }
        #expect(IPv4StubURLProtocol.requests == 1)

        await expectBlocked { try await api.fetchPlayerInfo(videoId: "v", client: .iOS) }
        #expect(IPv6StubURLProtocol.requests == 2)
        #expect(IPv4StubURLProtocol.requests == 1)
    }

    @Test("IPv4 first, then IPv4 unreachable: asks IPv6 again and reports its block")
    func preferredIPv4Unreachable() async throws {
        let api = makeAPI(ipv6: .botCheck, ipv4: .served)
        _ = try await api.fetchPlayerInfo(videoId: "v", client: .iOS)
        #expect(await api.playerRequestsUseIPv4())

        IPv4StubURLProtocol.answerValue = .unreachable
        await expectBlocked { try await api.fetchPlayerInfo(videoId: "v", client: .iOS) }
        #expect(IPv6StubURLProtocol.requests == 2)
        #expect(IPv4StubURLProtocol.requests == 3)
        #expect(await api.playerRequestsUseIPv4() == false)
    }

    @Test("One client refused over IPv4 right after another was served: the others go on asking there")
    func oneClientRefusedOverIPv4() async throws {
        let api = makeAPI(ipv6: .botCheck, ipv4: .served)
        _ = try await api.fetchPlayerInfo(videoId: "v", client: .iOS)

        IPv4StubURLProtocol.answerValue = .botCheck
        await expectBlocked { try await api.fetchPlayerInfo(videoId: "v", client: .android) }
        #expect(await api.playerRequestsUseIPv4())
        #expect(IPv6StubURLProtocol.requests == 1)
    }

    @Test("Served over IPv6: IPv4 is never asked")
    func servedOverIPv6() async throws {
        let api = makeAPI(ipv6: .served, ipv4: .served)

        _ = try await api.fetchPlayerInfo(videoId: "v", client: .iOS)
        #expect(IPv6StubURLProtocol.requests == 1)
        #expect(IPv4StubURLProtocol.requests == 0)
    }

    @Test("Without an IPv6 route the block was already IPv4's: no second request")
    func noIPv6Route() async {
        let api = makeAPI(ipv6: .botCheck, ipv4: .served)
        await api.setPathHasIPv6(false)

        await #expect(throws: APIError.self) { try await api.fetchPlayerInfo(videoId: "v", client: .iOS) }
        #expect(IPv4StubURLProtocol.requests == 0)
    }

    @Test("A stream issued to the IPv4 address needs IPv4 only where the system would take IPv6")
    func streamOverIPv4() async throws {
        let api = makeAPI(ipv6: .botCheck, ipv4: .served)
        let issuedToIPv4 = try #require(
            URL(string: "https://manifest.googlevideo.com/api/manifest/hls_variant/ip/203.0.113.7/file/index.m3u8"))
        let issuedToIPv6 = try #require(
            URL(string: "https://manifest.googlevideo.com/api/manifest/hls_variant/ip/2001:db8::7/file/index.m3u8"))
        #expect(await api.playsOnlyOverIPv4(issuedToIPv4))
        #expect(await api.playsOnlyOverIPv4(issuedToIPv6) == false)

        await api.setPathHasIPv6(false)
        #expect(await api.playsOnlyOverIPv4(issuedToIPv4) == false)
    }
}

@Suite("Relay CONNECT header")
struct ConnectRelayHeaderTests {

    private func target(_ header: String) -> ConnectRelay.ConnectHeader {
        ConnectRelay.connectTarget(Array(header.utf8))
    }

    @Test("A CONNECT to a YouTube host is relayed")
    func youTubeHost() {
        #expect(
            target("CONNECT www.youtube.com:443 HTTP/1.1\r\nHost: www.youtube.com:443\r\n\r\n")
                == .target(host: "www.youtube.com", port: 443))
        #expect(
            target("CONNECT youtubei.googleapis.com:443 HTTP/1.1\r\n\r\n")
                == .target(host: "youtubei.googleapis.com", port: 443))
        #expect(
            target("CONNECT rr4---sn-aaaa.googlevideo.com:443 HTTP/1.1\r\n\r\n")
                == .target(host: "rr4---sn-aaaa.googlevideo.com", port: 443))
    }

    @Test("A header without its blank line is read further")
    func incomplete() {
        #expect(target("CONNECT www.youtube.com:443 HTTP/1.1\r\n") == .incomplete)
    }

    @Test("Other hosts and other methods are refused")
    func refused() {
        #expect(target("CONNECT example.com:443 HTTP/1.1\r\n\r\n") == .refused)
        #expect(target("CONNECT notyoutube.com:443 HTTP/1.1\r\n\r\n") == .refused)
        #expect(target("GET / HTTP/1.1\r\nHost: www.youtube.com\r\n\r\n") == .refused)
        #expect(target("CONNECT www.youtube.com HTTP/1.1\r\n\r\n") == .refused)
    }
}

@Suite("Relay sessions")
struct ConnectRelaySessionTests {

    @Test("A request that starts after another one reset the relay fails, without a crash")
    func requestAfterReset() async throws {
        let relay = ConnectRelay(ipv4Only: true)
        let session = try #require(await relay.session(configuration: .ephemeral))
        relay.reset()

        let request = URLRequest(url: try #require(URL(string: "https://relay.invalid/")))
        await #expect(throws: URLError.self) { try await session.data(for: request) }
    }
}
