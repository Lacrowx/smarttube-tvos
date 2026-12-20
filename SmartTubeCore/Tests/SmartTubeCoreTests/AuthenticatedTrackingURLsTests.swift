import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - AuthenticatedTrackingURLsTests
//
// Watch-history pings must credit the view to the signed-in user's history. Root causes:
//
// A. The tracking params (ei/vm/of) must come from a SIGNED-IN player response. The
//    www.youtube.com WEB request (postWebSafari) rejects the TV sign-in with HTTP 400 on
//    every video, so the pings fell back to the signed-out iOS/VisionOS response's params,
//    which YouTube answers with 200 but never credits. Measured on the Apple TV on
//    2026-12-14: pings with the params of a signed-in TV-client /player response
//    (youtubei.googleapis.com, Bearer) reached the account's history within 15 s; pings
//    with signed-out params did not.
//
// B. The stats pings reused the server-supplied `baseUrl`, which frequently
//    points at `s.youtube.com`. Android rebuilds every ping against
//    `https://www.youtube.com/api/stats/…` — that prefix is exactly what its
//    OkHttp interceptor matches when attaching the Bearer token and
//    X-Goog-Visitor-Id, so the rebuild is what makes a ping attributable at all.
//    Pings without `ei`/`vm`/`of` are now skipped instead of fired blindly.
//
// The auth is the TV sign-in: the TV client request sends it as Bearer.

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [String: (statusCode: Int, body: Data)] = [:]
    /// Keyed by URL substring so tests avoid sending a non-Sendable [String: Any] across the actor.
    nonisolated(unsafe) static var capturedBodies: [String: Data] = [:]
    nonisolated(unsafe) static var capturedURLs: [String: URL] = [:]
    nonisolated(unsafe) static var capturedHeaders: [String: [String: String]] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url?.absoluteString ?? ""
        for key in Self.responses.keys where url.contains(key) {
            if let body = request.httpBodyOrAccumulated() {
                Self.capturedBodies[key] = body
            }
            Self.capturedURLs[key] = request.url
            Self.capturedHeaders[key] = request.allHTTPHeaderFields ?? [:]
        }
        let match = Self.responses.filter { url.contains($0.key) }.max(by: { $0.key.count < $1.key.count })
        let (statusCode, body) = match.map { ($0.value.statusCode, $0.value.body) } ?? (200, Data("{}".utf8))
        let httpResponse = HTTPURLResponse(
            url: request.url!, statusCode: statusCode, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private extension URLRequest {
    /// `httpBody` is nil for requests created via `URLSession`'s body-from-Data
    /// path in some configurations; `httpBodyStream` is the alternate path.
    /// Try both so the captured body is reliable across delegate/protocol setups.
    func httpBodyOrAccumulated() -> Data? {
        if let body = httpBody { return body }
        guard let stream = httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: bufferSize)
            if read > 0 { data.append(buffer, count: read) } else { break }
        }
        return data
    }
}

@Suite("Authenticated tracking URLs — endpoint + auth (#291)", .serialized)
struct AuthenticatedTrackingURLsTests {

    private func makeAPI(authToken: String? = "fake-token") -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        return InnerTubeAPI(authToken: authToken, session: session)
    }

    // MARK: - Existing-shape tests (updated for new endpoint)

    @Test("the actual /player request body includes playbackContext.contentPlaybackContext")
    func requestBodyIncludesPlaybackContext() async {
        // The "youtubei/v1/player" key is intentionally longer than "youtube.com/" (12 chars)
        // so the stub dispatch picks the player response (not the STS homepage response) for
        // the actual /player request.
        StubURLProtocol.responses = [
            "youtube.com/": (200, Data("\"STS\":12345".utf8)),
            "youtubei/v1/player": (200, Data("{}".utf8)),
        ]
        StubURLProtocol.capturedBodies = [:]
        let api = makeAPI()
        _ = await api.fetchAuthenticatedTrackingURLs(videoId: "testvid123")

        guard let playerBodyData = StubURLProtocol.capturedBodies["youtubei/v1/player"],
            let body = try? JSONSerialization.jsonObject(with: playerBodyData) as? [String: Any]
        else {
            Issue.record("No request body captured for /player")
            return
        }
        let playbackContext = body["playbackContext"] as? [String: Any]
        let cpbc = playbackContext?["contentPlaybackContext"] as? [String: Any]
        #expect(
            cpbc != nil,
            "Body must include playbackContext.contentPlaybackContext — its absence is why playbackTracking never came back from YouTube"
        )
        #expect(cpbc?["html5Preference"] as? String == "HTML5_PREF_WANTS")
        #expect(body["videoId"] as? String == "testvid123")
    }

    @Test("fetchAuthenticatedTrackingURLs extracts URLs when playbackTracking is present")
    func extractsTrackingURLsWhenPresent() async {
        let playerResponse: [String: Any] = [
            "videoDetails": ["videoId": "testvid123"],
            "playabilityStatus": ["status": "OK"],
            "streamingData": ["formats": [], "adaptiveFormats": []],
            "playbackTracking": [
                "videostatsPlaybackUrl": [
                    "baseUrl": "https://www.youtube.com/api/stats/playback?ns=yt&c=TVHTML5&cver=7.0&ver=2"
                ],
                "videostatsWatchtimeUrl": [
                    "baseUrl": "https://www.youtube.com/api/stats/watchtime?ns=yt&c=TVHTML5&cver=7.0&ver=2"
                ],
            ],
        ]
        let responseData = try! JSONSerialization.data(withJSONObject: playerResponse)
        StubURLProtocol.responses = [
            "youtube.com/": (200, Data("\"STS\":12345".utf8)),
            "youtubei/v1/player": (200, responseData),
        ]
        let api = makeAPI()
        let result = await api.fetchAuthenticatedTrackingURLs(videoId: "testvid123")

        #expect(result != nil, "Must extract tracking URLs from a response that includes playbackTracking")
        #expect(result?.playbackURL.absoluteString.contains("api/stats/playback") == true)
        #expect(result?.watchtimeURL.absoluteString.contains("api/stats/watchtime") == true)
    }

    @Test("fetchAuthenticatedTrackingURLs returns nil without an auth token")
    func returnsNilWithoutAuth() async {
        let api = makeAPI(authToken: nil)
        let result = await api.fetchAuthenticatedTrackingURLs(videoId: "testvid123")
        #expect(result == nil)
    }

    // MARK: - New tests for the actual fix (#291)

    @Test("fetchAuthenticatedTrackingURLs asks the signed-in TV client on googleapis.com")
    func fetchesFromSignedInTVClient() async {
        // www.youtube.com rejects the TV sign-in (HTTP 400), so its params were never
        // account-bound. The TV client accepts it and returns playbackTracking.
        StubURLProtocol.responses = [
            "youtube.com/": (200, Data("\"STS\":12345".utf8)),
            "youtubei/v1/player": (200, Data("{}".utf8)),
        ]
        StubURLProtocol.capturedURLs = [:]
        StubURLProtocol.capturedBodies = [:]
        StubURLProtocol.capturedHeaders = [:]
        let api = makeAPI()
        _ = await api.fetchAuthenticatedTrackingURLs(videoId: "testvid123")

        guard let playerURL = StubURLProtocol.capturedURLs["youtubei/v1/player"],
            let bodyData = StubURLProtocol.capturedBodies["youtubei/v1/player"],
            let body = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
        else {
            Issue.record("No /player request captured")
            return
        }
        #expect(playerURL.host == "youtubei.googleapis.com", "Captured: \(playerURL.absoluteString)")
        let client = (body["context"] as? [String: Any])?["client"] as? [String: Any]
        #expect(client?["clientName"] as? String == InnerTubeClients.TV.name)
        #expect(
            StubURLProtocol.capturedHeaders["youtubei/v1/player"]?["X-YouTube-Client-Name"]
                == InnerTubeClients.TV.nameID)
    }

    @Test("fetchAuthenticatedTrackingURLs uses Bearer auth")
    func trackingFetchUsesBearer() async {
        StubURLProtocol.responses = [
            "youtube.com/": (200, Data("\"STS\":12345".utf8)),
            "youtubei/v1/player": (200, Data("{}".utf8)),
        ]
        StubURLProtocol.capturedHeaders = [:]
        let api = makeAPI()
        _ = await api.fetchAuthenticatedTrackingURLs(videoId: "testvid123")

        let auth = StubURLProtocol.capturedHeaders["youtubei/v1/player"]?["Authorization"]
        #expect(auth == "Bearer fake-token")
    }

    @Test("a ping goes out in the session its addresses came from, also after Home has a new one")
    func pingKeepsItsSession() async {
        let address = "https://www.youtube.com/api/stats/watchtime?ei=E&vm=V&of=O"
        StubURLProtocol.responses = [
            "youtube.com/": (200, Data("\"STS\":12345".utf8)),
            "youtubei/v1/player": (
                200,
                Data(
                    #"{"playbackTracking": {"videostatsPlaybackUrl": {"baseUrl": "\#(address)"}, "videostatsWatchtimeUrl": {"baseUrl": "\#(address)"}}}"#
                        .utf8)
            ),
            "api/stats/playback": (200, Data()),
        ]
        StubURLProtocol.capturedHeaders = [:]
        let api = makeAPI()
        await api.updateVisitorData("at-load")
        let urls = await api.fetchAuthenticatedTrackingURLs(videoId: "v")
        await api.updateVisitorData("after-refresh")

        await api.reportPlaybackStarted(
            videoId: "v", cpn: "cpn", trackingURLs: urls, lengthSeconds: 10, startPosition: 0)

        #expect(StubURLProtocol.capturedHeaders["api/stats/playback"]?["X-Goog-Visitor-Id"] == "at-load")
    }

    // MARK: - Stats URL construction (Android parity)

    private static func session() -> InnerTubeAPI.TrackingSession {
        InnerTubeAPI.TrackingSession(
            eventId: "EVENT", visitorMonitoring: "VM", ofParam: "OF", playlistId: nil)
    }

    @Test("stats pings are rebuilt against www.youtube.com")
    func statsURLUsesWWWHost() {
        // The server-supplied baseUrl often points at s.youtube.com, which is not the
        // host YouTube attributes authenticated pings on (Android rebuilds it too).
        let url = InnerTubeAPI.statsURL("watchtime", session: Self.session(), params: ["docid": "abc123"])
        #expect(url?.host == "www.youtube.com", "Stats ping must target www.youtube.com. Actual: \(url?.host ?? "nil")")
        #expect(url?.path == "/api/stats/watchtime")
    }

    @Test("stats pings carry ns, ver and the ei/vm/of session params")
    func statsURLCarriesSessionParams() {
        let url = InnerTubeAPI.statsURL("playback", session: Self.session(), params: ["docid": "abc123"])
        let items = URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        #expect(value("ns") == "yt")
        #expect(value("ver") == "2")
        #expect(value("ei") == "EVENT")
        #expect(value("vm") == "VM")
        #expect(value("of") == "OF")
        #expect(value("docid") == "abc123")
    }

    @Test("a + in a session param reaches the server as a +, not a space")
    func statsURLEncodesPlus() throws {
        let session = InnerTubeAPI.TrackingSession(
            eventId: "E", visitorMonitoring: "a+b", ofParam: "O", playlistId: nil)
        let url = try #require(InnerTubeAPI.statsURL("playback", session: session, params: [:]))
        #expect(url.absoluteString.contains("vm=a%2Bb"))
    }

    @Test("the recording of a stream that has ended isn't live now", arguments: [true, false])
    func liveNow(isLive: Bool) throws {
        let json: [String: Any] = [
            "playabilityStatus": ["status": "OK"],
            "streamingData": ["hlsManifestUrl": "https://example.com/master.m3u8"],
            "videoDetails": ["isLiveContent": true, "isLive": isLive],
        ]
        let info = try InnerTubeAPI().parsePlayerInfo(from: json, videoId: "x")
        #expect(info.video.isLive)
        #expect(info.isLiveNow == isLive)
    }

    @Test("a caption URL keeps its encoded + when fmt=vtt is added")
    func captionURLKeepsEncodedPlus() throws {
        let json: [String: Any] = [
            "playabilityStatus": ["status": "OK"],
            "streamingData": ["hlsManifestUrl": "https://example.com/master.m3u8"],
            "captions": [
                "playerCaptionsTracklistRenderer": [
                    "captionTracks": [
                        [
                            "baseUrl": "https://www.youtube.com/api/timedtext?v=x&signature=A%2BB&fmt=srv3",
                            "languageCode": "en", "vssId": ".en",
                        ]
                    ]
                ]
            ],
        ]
        let info = try InnerTubeAPI().parsePlayerInfo(from: json, videoId: "x")
        let url = try #require(info.captionTracks.first?.baseURL.absoluteString)
        #expect(url == "https://www.youtube.com/api/timedtext?v=x&signature=A%2BB&fmt=vtt")
    }

    @Test("a caption track with an empty name is called by its language")
    func captionWithoutName() throws {
        let json: [String: Any] = [
            "playabilityStatus": ["status": "OK"],
            "streamingData": ["hlsManifestUrl": "https://example.com/master.m3u8"],
            "captions": [
                "playerCaptionsTracklistRenderer": [
                    "captionTracks": [
                        [
                            "baseUrl": "https://www.youtube.com/api/timedtext?v=x", "languageCode": "en",
                            "name": ["runs": [[String: Any]]()],
                        ]
                    ]
                ]
            ],
        ]
        #expect(try InnerTubeAPI().parsePlayerInfo(from: json, videoId: "x").captionTracks.map(\.name) == ["en"])
    }

    @Test("tracking session is only derived when ei, vm and of are all present")
    func trackingSessionRequiresAllParams() {
        func urls(_ query: String) -> PlaybackTrackingURLs {
            PlaybackTrackingURLs(
                playbackURL: URL(string: "https://s.youtube.com/api/stats/playback?\(query)")!,
                watchtimeURL: URL(string: "https://s.youtube.com/api/stats/watchtime?\(query)")!)
        }
        #expect(InnerTubeAPI.trackingSession(from: urls("ei=E&vm=V&of=O")) != nil)
        #expect(InnerTubeAPI.trackingSession(from: urls("ei=E&vm=V")) == nil, "Missing of must bail out")
        #expect(InnerTubeAPI.trackingSession(from: urls("vm=V&of=O")) == nil, "Missing ei must bail out")
        #expect(InnerTubeAPI.trackingSession(from: urls("ei=E&vm=&of=O")) == nil, "Empty vm must bail out")
        #expect(InnerTubeAPI.trackingSession(from: nil) == nil)
    }

    @Test("playlist id is forwarded when the tracking URL carries one")
    func trackingSessionForwardsPlaylistId() {
        let urls = PlaybackTrackingURLs(
            playbackURL: URL(string: "https://s.youtube.com/api/stats/playback?ei=E&vm=V&of=O&plid=PL1")!,
            watchtimeURL: URL(string: "https://s.youtube.com/api/stats/watchtime?ei=E&vm=V&of=O&plid=PL1")!)
        #expect(InnerTubeAPI.trackingSession(from: urls)?.playlistId == "PL1")
    }

    @Test("durations are formatted with millisecond precision")
    func secondsAreFormattedLikeAndroid() {
        #expect(InnerTubeAPI.formatSeconds(119.4053) == "119.405")
        #expect(InnerTubeAPI.formatSeconds(0) == "0.000")
        #expect(InnerTubeAPI.formatSeconds(-5) == "0.000", "Negative positions must clamp to zero")
    }
}
