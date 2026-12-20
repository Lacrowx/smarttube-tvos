import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - Samsung TV client with the TV sign-in
//
// On a network YouTube bot-checks, the TVHTML5 client with a Samsung TV identity and the TV
// sign-in still returns adaptive formats with direct URLs above 1080p.

private final class PlayerStubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Captured {
        let request: URLRequest
        let body: [String: Any]
        var clientName: String? { client["clientName"] as? String }
        var client: [String: Any] { (body["context"] as? [String: Any])?["client"] as? [String: Any] ?? [:] }
    }

    nonisolated(unsafe) static var captured: [Captured] = []

    static func reset() {
        captured = []
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let captured = Captured(request: request, body: Self.jsonBody(of: request))
        Self.captured.append(captured)
        let json: [String: Any] = [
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

@Suite("Samsung TV client with the TV sign-in", .serialized)
struct TVSamsungSignedInTests {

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

    @Test("sends the Samsung TV identity with Bearer auth on googleapis.com, no Origin, no API key")
    func sendsSignedInSamsungTVRequest() async throws {
        PlayerStubURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlayerStubURLProtocol.self]
        let api = InnerTubeAPI(authToken: "tv-token", session: URLSession(configuration: config))

        let info = try await api.fetchPlayerInfo(videoId: "video-a", client: .tvSamsung(signatureTimestamp: 20779))

        let sent = try #require(PlayerStubURLProtocol.captured.first)
        #expect(sent.request.url?.host == "youtubei.googleapis.com")
        #expect(sent.request.url?.query?.contains("key=") != true)
        #expect(sent.request.value(forHTTPHeaderField: "Authorization") == "Bearer tv-token")
        #expect(sent.request.value(forHTTPHeaderField: "Origin") == nil)
        #expect(sent.request.value(forHTTPHeaderField: "User-Agent") == InnerTubeClients.TVSamsung.userAgent)
        #expect(sent.request.value(forHTTPHeaderField: "X-YouTube-Client-Name") == "7")
        #expect(sent.request.value(forHTTPHeaderField: "X-YouTube-Client-Version") == "5.20260707")
        #expect(sent.client["clientName"] as? String == "TVHTML5")
        #expect(sent.client["deviceModel"] as? String == "UKS9800")
        #expect(sent.body["videoId"] as? String == "video-a")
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
            try await api.fetchPlayerInfo(videoId: "video-a", client: .tvSamsung(signatureTimestamp: 20779))
        }
        #expect(PlayerStubURLProtocol.captured.isEmpty)
    }

}

// MARK: - What the TV says when playback is blocked

@Suite("Playback-block guidance")
struct PlaybackBlockGuidanceTests {
    @Test("signed out: sign in on the TV")
    func signedOut() {
        let text = PlaybackBlockGuidance.message(signedIn: false)
        #expect(text.contains("Sign in with Google in Settings → Account"))
    }

    @Test("signed in: sign out and in again")
    func signedIn() {
        let text = PlaybackBlockGuidance.message(signedIn: true)
        #expect(text.contains("Sign out and sign in again"))
        #expect(!text.contains("iPhone"))
    }
}
