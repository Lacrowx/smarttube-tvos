import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Samsung TV client through the web session
//
// On a network YouTube bot-checks, the TVHTML5 client with a Samsung TV identity and the web
// session's auth still returns adaptive formats with direct URLs above 1080p; MWEB is the
// fallback when that request fails.

private final class PlayerStubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Captured {
        let request: URLRequest
        let body: [String: Any]
        var clientName: String? { client["clientName"] as? String }
        var client: [String: Any] { (body["context"] as? [String: Any])?["client"] as? [String: Any] ?? [:] }
    }

    nonisolated(unsafe) static var captured: [Captured] = []
    /// Client names to answer with "The page needs to be reloaded." instead of formats.
    nonisolated(unsafe) static var failingClients: Set<String> = []

    static func reset() {
        captured = []
        failingClients = []
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let captured = Captured(request: request, body: Self.jsonBody(of: request))
        Self.captured.append(captured)
        let json: [String: Any]
        if Self.failingClients.contains(captured.clientName ?? "") {
            json = ["playabilityStatus": ["status": "ERROR", "reason": "The page needs to be reloaded."]]
        } else {
            json = [
                "playabilityStatus": ["status": "OK"],
                "streamingData": [
                    "adaptiveFormats": [
                        [
                            "itag": 401, "url": "https://example.com/\(captured.clientName ?? "none")/401?n=abc",
                            "mimeType": #"video/mp4; codecs="av01.0.12M.08""#, "width": 3840, "height": 2160,
                            "qualityLabel": "2160p",
                        ]
                    ]
                ],
            ]
        }
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]),
            let data = try? JSONSerialization.data(withJSONObject: json)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// URLSession hands the body to URLProtocol as a stream.
    private static func jsonBody(of request: URLRequest) -> [String: Any] {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}

private func makeStubbedAPI() async -> InnerTubeAPI {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [PlayerStubURLProtocol.self]
    let api = InnerTubeAPI(authToken: nil, session: URLSession(configuration: config))
    await api.setSAPISID("test-sapisid")
    return api
}

@Suite("Samsung TV client through the web session", .serialized)
struct TVSamsungWebSessionTests {

    @Test("client identity matches yt-dlp's tv_samsung")
    func clientIdentity() {
        #expect(InnerTubeClients.TVSamsung.name == "TVHTML5")
        #expect(InnerTubeClients.TVSamsung.nameID == "7")
        #expect(InnerTubeClients.TVSamsung.version == "5.20260707")
        #expect(InnerTubeClients.TVSamsung.deviceMake == "Samsung")
        #expect(InnerTubeClients.TVSamsung.deviceModel == "UKS9800")
        #expect(InnerTubeClients.TVSamsung.osName == "Tizen")
        #expect(InnerTubeClients.TVSamsung.osVersion == "2.4.0")
        #expect(InnerTubeClients.TVSamsung.userAgent.contains("SMART-TV; Linux; Tizen 2.4.0"))
    }

    @Test("sends the Samsung TV identity, the web session's auth and the signature timestamp")
    func sendsSamsungTVRequest() async throws {
        PlayerStubURLProtocol.reset()
        let api = await makeStubbedAPI()

        let info = try await api.fetchPlayerInfoTVSamsungWebSession(videoId: "video-a", signatureTimestamp: 20779)

        let sent = try #require(PlayerStubURLProtocol.captured.first)
        #expect(PlayerStubURLProtocol.captured.count == 1)
        #expect(sent.request.url?.host == "www.youtube.com")
        #expect(sent.request.url?.path.hasSuffix("/player") == true)
        #expect(sent.request.value(forHTTPHeaderField: "User-Agent") == InnerTubeClients.TVSamsung.userAgent)
        #expect(sent.request.value(forHTTPHeaderField: "X-YouTube-Client-Name") == "7")
        #expect(sent.request.value(forHTTPHeaderField: "X-YouTube-Client-Version") == "5.20260707")
        #expect(sent.request.value(forHTTPHeaderField: "Origin") == "https://www.youtube.com")
        #expect(sent.request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("SAPISIDHASH ") == true)
        #expect(sent.client["clientName"] as? String == "TVHTML5")
        #expect(sent.client["clientVersion"] as? String == "5.20260707")
        #expect(sent.client["deviceMake"] as? String == "Samsung")
        #expect(sent.client["deviceModel"] as? String == "UKS9800")
        #expect(sent.client["osName"] as? String == "Tizen")
        #expect(sent.client["osVersion"] as? String == "2.4.0")
        #expect(sent.client["userAgent"] as? String == InnerTubeClients.TVSamsung.userAgent)
        #expect(sent.body["videoId"] as? String == "video-a")
        let playback = (sent.body["playbackContext"] as? [String: Any])?["contentPlaybackContext"] as? [String: Any]
        #expect(playback?["signatureTimestamp"] as? Int == 20779)
        #expect(info.formats.first?.url?.absoluteString == "https://example.com/TVHTML5/401?n=abc")
    }

    @Test("with the TV sign-in: Bearer auth on googleapis.com, no Origin, no API key, no web session")
    func sendsSignedInSamsungTVRequest() async throws {
        PlayerStubURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlayerStubURLProtocol.self]
        let api = InnerTubeAPI(authToken: "tv-token", session: URLSession(configuration: config))

        let info = try await api.fetchPlayerInfoTVSamsungSignedIn(videoId: "video-a", signatureTimestamp: 20779)

        let sent = try #require(PlayerStubURLProtocol.captured.first)
        #expect(sent.request.url?.host == "youtubei.googleapis.com")
        #expect(sent.request.url?.query?.contains("key=") != true)
        #expect(sent.request.value(forHTTPHeaderField: "Authorization") == "Bearer tv-token")
        #expect(sent.request.value(forHTTPHeaderField: "Origin") == nil)
        #expect(sent.request.value(forHTTPHeaderField: "User-Agent") == InnerTubeClients.TVSamsung.userAgent)
        #expect(sent.client["deviceModel"] as? String == "UKS9800")
        let playback = (sent.body["playbackContext"] as? [String: Any])?["contentPlaybackContext"] as? [String: Any]
        #expect(playback?["signatureTimestamp"] as? Int == 20779)
        #expect(info.formats.first?.url?.absoluteString == "https://example.com/TVHTML5/401?n=abc")
    }

    @Test("with the TV sign-in but signed out: no request")
    func signedInRequestNeedsToken() async {
        PlayerStubURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlayerStubURLProtocol.self]
        let api = InnerTubeAPI(authToken: nil, session: URLSession(configuration: config))

        await #expect(throws: APIError.self) {
            try await api.fetchPlayerInfoTVSamsungSignedIn(videoId: "video-a", signatureTimestamp: 20779)
        }
        #expect(PlayerStubURLProtocol.captured.isEmpty)
    }

    @Test("adaptive formats come from the Samsung TV client without asking MWEB")
    func adaptivePrefersSamsungTV() async throws {
        PlayerStubURLProtocol.reset()
        let api = await makeStubbedAPI()

        let info = try await api.fetchAdaptivePlayerInfoWebSession(videoId: "video-a", signatureTimestamp: 20779)

        #expect(PlayerStubURLProtocol.captured.map(\.clientName) == ["TVHTML5"])
        #expect(info.formats.first?.url?.absoluteString == "https://example.com/TVHTML5/401?n=abc")
    }

    @Test("adaptive formats fall back to MWEB when the Samsung TV request fails")
    func adaptiveFallsBackToMWEB() async throws {
        PlayerStubURLProtocol.reset()
        PlayerStubURLProtocol.failingClients = ["TVHTML5"]
        let api = await makeStubbedAPI()

        let info = try await api.fetchAdaptivePlayerInfoWebSession(videoId: "video-a", signatureTimestamp: 20779)

        #expect(PlayerStubURLProtocol.captured.map(\.clientName) == ["TVHTML5", "MWEB"])
        #expect(info.formats.first?.url?.absoluteString == "https://example.com/MWEB/401?n=abc")
    }
}

// MARK: - What the TV says when playback is blocked

@Suite("Playback-block guidance")
struct PlaybackBlockGuidanceTests {
    @Test("signed out: sign in on the TV")
    func signedOut() {
        let text = PlaybackBlockGuidance.message(signedIn: false, hasWebSession: false)
        #expect(text.contains("Sign in with Google in Settings → Account"))
    }

    @Test("signed in without a website sign-in: sign in again, then the iPhone website sign-in")
    func signedInOnly() {
        let text = PlaybackBlockGuidance.message(signedIn: true, hasWebSession: false)
        #expect(text.contains("Sign out and sign in again"))
        #expect(text.contains("Use YouTube Website Sign-In from iPhone"))
    }

    @Test("website sign-in present: renew it")
    func withWebSession() {
        let text = PlaybackBlockGuidance.message(signedIn: true, hasWebSession: true)
        #expect(text.contains("Sign Out of YouTube Website"))
        #expect(text.contains("send a new one from your iPhone"))
    }
}
