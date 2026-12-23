import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - InnerTubeRequestGoldenTests
//
// What each InnerTube client sends: URL, headers and body (keys sorted). Any change to a
// client's request shows up here, so a refactor of the request path can prove it changes
// nothing.

private final class GoldenURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var requests: [String] = []

    static func reset() { lock.withLock { requests = [] } }
    /// The rendered InnerTube requests (`/youtubei/v1/…`), in order.
    static func recorded() -> [String] { lock.withLock { requests } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let body: String
        if url.path.hasPrefix("/youtubei/") {
            Self.lock.withLock { Self.requests.append(Self.render(request)) }
            body = "{}"
        } else if url.path == "/watch" {
            body = #"<script>ytcfg.set({"VISITOR_DATA":"seeded-visitor"});</script>"#
        } else {
            body = #"<script>ytcfg.set({"STS":20437});</script>"#
        }
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func render(_ request: URLRequest) -> String {
        // URLSession adds Content-Length from the body, which is compared itself.
        let headers = (request.allHTTPHeaderFields ?? [:]).filter { $0.key != "Content-Length" }
            .sorted { $0.key < $1.key }
            .map { "\($0.key): \($0.value)" }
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
        let json = (try? JSONSerialization.jsonObject(with: data)) ?? [:]
        let sorted = (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])) ?? Data()
        let lines =
            ["\(request.httpMethod ?? "?") \(request.url?.absoluteString ?? "")"] + headers
            + [String(bytes: sorted, encoding: .utf8) ?? ""]
        return lines.joined(separator: "\n")
    }
}

extension InnerTubeAPI {
    fileprivate func setVisitorDataForGoldenTests(_ value: String?) { homeVisitorData = value }
}

@Suite("InnerTube requests per client", .serialized)
struct InnerTubeRequestGoldenTests {

    private static let webKey = "AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8"  // gitleaks:allow
    private static let tvKey = "AIzaSyDCU8mBbAkSfXX4txZFpEpPEBoAOUMCxkU"  // gitleaks:allow

    private func makeAPI(token: String? = nil, pageId: String? = nil, region: String = "US") async -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GoldenURLProtocol.self]
        let channel = ActiveChannel()
        channel.set(pageId: pageId)
        let api = InnerTubeAPI(
            authToken: token, session: URLSession(configuration: config), activeChannel: channel, region: region)
        await api.setVisitorDataForGoldenTests("visitor-1")
        GoldenURLProtocol.reset()
        return api
    }

    /// The one InnerTube request a call sent.
    private func onlyRequest(sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
        let recorded = GoldenURLProtocol.recorded()
        #expect(recorded.count == 1, sourceLocation: sourceLocation)
        return try #require(recorded.last, sourceLocation: sourceLocation)
    }

    /// Compares line by line, so a failure names the line that differs.
    private func expectLines(
        _ actual: String, _ expected: String, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let actualLines = actual.split(separator: "\n", omittingEmptySubsequences: false)
        let expectedLines = expected.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, line) in expectedLines.enumerated() {
            #expect(actualLines[safe: index] == line, sourceLocation: sourceLocation)
        }
        #expect(actualLines.count == expectedLines.count, sourceLocation: sourceLocation)
    }

    // MARK: - Player clients

    @Test("iOS /player")
    func iOSPlayer() async throws {
        let api = await makeAPI(token: "tv-token")
        _ = try? await api.fetchPlayerInfo(videoId: "vid", client: .iOS)
        typealias Client = InnerTubeClients.iOS
        let osVersion = Client.currentOSVersionString.replacingOccurrences(of: "_", with: ".")
        try expectLines(
            onlyRequest(),
            """
            POST https://youtubei.googleapis.com/youtubei/v1/player?key=\(Self.webKey)
            Content-Type: application/json
            User-Agent: \(Client.userAgent)
            X-YouTube-Client-Name: 5
            X-YouTube-Client-Version: \(Client.version)
            {"contentCheckOk":true,"context":{"client":{"clientName":"iOS","clientScreen":"WATCH","clientVersion":"\(Client.version)","deviceMake":"Apple","deviceModel":"iPhone16,2","gl":"US","hl":"en","osName":"iPhone","osVersion":"\(osVersion)"}},"racyCheckOk":true,"videoId":"vid"}
            """)
    }

    @Test("Android /player")
    func androidPlayer() async throws {
        let api = await makeAPI(token: "tv-token")
        _ = try? await api.fetchPlayerInfo(videoId: "vid", client: .android)
        typealias Client = InnerTubeClients.Android
        try expectLines(
            onlyRequest(),
            """
            POST https://youtubei.googleapis.com/youtubei/v1/player?key=\(Self.webKey)
            Content-Type: application/json
            User-Agent: \(Client.userAgent)
            X-YouTube-Client-Name: 3
            X-YouTube-Client-Version: \(Client.version)
            {"contentCheckOk":true,"context":{"client":{"androidSdkVersion":30,"clientName":"ANDROID","clientVersion":"\(Client.version)","gl":"US","hl":"en","osName":"Android","osVersion":"11"}},"racyCheckOk":true,"videoId":"vid"}
            """)
    }

    @Test("Android VR /player")
    func androidVRPlayer() async throws {
        let api = await makeAPI(token: "tv-token")
        _ = try? await api.fetchPlayerInfo(videoId: "vid", client: .androidVR)
        typealias Client = InnerTubeClients.AndroidVR
        let userAgent = Client.userAgent.replacingOccurrences(of: "/", with: "\\/")
        try expectLines(
            onlyRequest(),
            """
            POST https://www.youtube.com/youtubei/v1/player?key=\(Self.tvKey)&prettyPrint=false
            Content-Type: application/json
            Origin: https://www.youtube.com
            User-Agent: \(Client.userAgent)
            X-Goog-Visitor-Id: visitor-1
            X-YouTube-Client-Name: 28
            X-YouTube-Client-Version: \(Client.version)
            {"contentCheckOk":true,"context":{"client":{"androidSdkVersion":32,"clientName":"ANDROID_VR","clientVersion":"\(Client.version)","deviceMake":"Oculus","deviceModel":"Quest 3","osName":"Android","osVersion":"12L","userAgent":"\(userAgent)","visitorData":"visitor-1"}},"playbackContext":{"contentPlaybackContext":{"html5Preference":"HTML5_PREF_WANTS","signatureTimestamp":20437}},"racyCheckOk":true,"videoId":"vid"}
            """)
    }

    @Test("VisionOS /player")
    func visionOSPlayer() async throws {
        let api = await makeAPI(token: "tv-token")
        _ = try? await api.fetchPlayerInfo(videoId: "vid", client: .visionOS)
        typealias Client = InnerTubeClients.VisionOS
        let userAgent = Client.userAgent.replacingOccurrences(of: "/", with: "\\/")
        try expectLines(
            onlyRequest(),
            """
            POST https://www.youtube.com/youtubei/v1/player?key=\(Self.webKey)&prettyPrint=false
            Content-Type: application/json
            Origin: https://www.youtube.com
            User-Agent: \(Client.userAgent)
            X-Goog-Visitor-Id: seeded-visitor
            X-YouTube-Client-Name: 101
            X-YouTube-Client-Version: \(Client.version)
            {"contentCheckOk":true,"context":{"client":{"clientName":"VISIONOS","clientVersion":"\(Client.version)","deviceMake":"Apple","deviceModel":"RealityDevice17,1","osName":"visionOS","osVersion":"26.5.23O471","userAgent":"\(userAgent)","visitorData":"seeded-visitor"}},"playbackContext":{"contentPlaybackContext":{"html5Preference":"HTML5_PREF_WANTS"}},"racyCheckOk":true,"videoId":"vid"}
            """)
    }

    @Test("YouTube Studio for iOS /player")
    func iOSProducerPlayer() async throws {
        let api = await makeAPI(token: "tv-token")
        _ = try? await api.fetchPlayerInfo(videoId: "vid", client: .iOSProducer)
        typealias Client = InnerTubeClients.IOSProducer
        try expectLines(
            onlyRequest(),
            """
            POST https://www.youtube.com/youtubei/v1/player?key=\(Self.webKey)&prettyPrint=false
            Content-Type: application/json
            Origin: https://www.youtube.com
            User-Agent: \(Client.userAgent)
            X-Goog-Visitor-Id: visitor-1
            X-YouTube-Client-Name: 92
            X-YouTube-Client-Version: \(Client.version)
            {"contentCheckOk":true,"context":{"client":{"clientName":"IOS_PRODUCER","clientVersion":"\(Client.version)","deviceMake":"Apple","deviceModel":"iPhone16,2","osName":"iPhone","osVersion":"\(Client.osVersion)","visitorData":"visitor-1"}},"playbackContext":{"contentPlaybackContext":{"html5Preference":"HTML5_PREF_WANTS"}},"racyCheckOk":true,"videoId":"vid"}
            """)
    }

    @Test("Google app for iOS /player")
    func iOSGoogleAppPlayer() async throws {
        let api = await makeAPI(token: "tv-token")
        _ = try? await api.fetchPlayerInfo(videoId: "vid", client: .iOSGoogleApp)
        typealias Client = InnerTubeClients.IOSGoogleApp
        try expectLines(
            onlyRequest(),
            """
            POST https://www.youtube.com/youtubei/v1/player?key=\(Self.webKey)&prettyPrint=false
            Content-Type: application/json
            Origin: https://www.youtube.com
            User-Agent: \(Client.userAgent)
            X-Goog-Visitor-Id: visitor-1
            {"contentCheckOk":true,"context":{"client":{"clientName":"IOS_GOOGLE_APP","clientVersion":"\(Client.version)","deviceMake":"Apple","deviceModel":"iPhone16,2","osName":"iPhone","osVersion":"\(Client.osVersion)","visitorData":"visitor-1"}},"playbackContext":{"contentPlaybackContext":{"html5Preference":"HTML5_PREF_WANTS"}},"racyCheckOk":true,"videoId":"vid"}
            """)
    }

    @Test("Google app for Android /player")
    func androidGoogleAppPlayer() async throws {
        let api = await makeAPI(token: "tv-token")
        _ = try? await api.fetchPlayerInfo(videoId: "vid", client: .androidGoogleApp)
        typealias Client = InnerTubeClients.AndroidGoogleApp
        try expectLines(
            onlyRequest(),
            """
            POST https://www.youtube.com/youtubei/v1/player?key=\(Self.webKey)&prettyPrint=false
            Content-Type: application/json
            Origin: https://www.youtube.com
            User-Agent: \(Client.userAgent)
            X-Goog-Visitor-Id: visitor-1
            {"contentCheckOk":true,"context":{"client":{"androidSdkVersion":34,"clientName":"ANDROID_GOOGLE_APP","clientVersion":"\(Client.version)","deviceMake":"Google","deviceModel":"Pixel 8","osName":"Android","osVersion":"14","visitorData":"visitor-1"}},"playbackContext":{"contentPlaybackContext":{"html5Preference":"HTML5_PREF_WANTS"}},"racyCheckOk":true,"videoId":"vid"}
            """)
    }

    @Test("Samsung TV /player with the TV sign-in")
    func tvSamsungPlayer() async throws {
        let api = await makeAPI(token: "tv-token", pageId: "page-1")
        _ = try? await api.fetchPlayerInfo(videoId: "vid", client: .tvSamsung(signatureTimestamp: 20437))
        typealias Client = InnerTubeClients.TVSamsung
        let userAgent = Client.userAgent.replacingOccurrences(of: "/", with: "\\/")
        try expectLines(
            onlyRequest(),
            """
            POST https://youtubei.googleapis.com/youtubei/v1/player
            Authorization: Bearer tv-token
            Content-Type: application/json
            User-Agent: \(Client.userAgent)
            X-Goog-Pageid: page-1
            X-YouTube-Client-Name: 7
            X-YouTube-Client-Version: \(Client.version)
            {"contentCheckOk":true,"context":{"client":{"clientName":"TVHTML5","clientVersion":"\(Client.version)","deviceMake":"Samsung","deviceModel":"UKS9800","gl":"US","hl":"en","osName":"Tizen","osVersion":"2.4.0","userAgent":"\(userAgent)"}},"playbackContext":{"contentPlaybackContext":{"html5Preference":"HTML5_PREF_WANTS","signatureTimestamp":20437}},"racyCheckOk":true,"videoId":"vid"}
            """)
    }

    @Test("Samsung TV /player for SABR names the version asked for, in the header and the body")
    func tvSamsungSABRPlayer() async throws {
        let api = await makeAPI(token: "tv-token", pageId: "page-1")
        _ = try? await api.fetchSABRInfo(
            videoId: "vid", client: .tvSamsungSABR(version: "8.1", signatureTimestamp: 20437))
        typealias Client = InnerTubeClients.TVSamsung
        let userAgent = Client.userAgent.replacingOccurrences(of: "/", with: "\\/")
        try expectLines(
            onlyRequest(),
            """
            POST https://youtubei.googleapis.com/youtubei/v1/player
            Authorization: Bearer tv-token
            Content-Type: application/json
            User-Agent: \(Client.userAgent)
            X-Goog-Pageid: page-1
            X-YouTube-Client-Name: 7
            X-YouTube-Client-Version: 8.1
            {"contentCheckOk":true,"context":{"client":{"clientName":"TVHTML5","clientVersion":"8.1","deviceMake":"Samsung","deviceModel":"UKS9800","gl":"US","hl":"en","osName":"Tizen","osVersion":"2.4.0","userAgent":"\(userAgent)"}},"playbackContext":{"contentPlaybackContext":{"html5Preference":"HTML5_PREF_WANTS","signatureTimestamp":20437}},"racyCheckOk":true,"videoId":"vid"}
            """)
    }

    @Test("Generic Cobalt TV /player with the TV sign-in")
    func tvDowngradedPlayer() async throws {
        let api = await makeAPI(token: "tv-token", pageId: "page-1")
        _ = try? await api.fetchPlayerInfo(videoId: "vid", client: .tvDowngraded(signatureTimestamp: 20_796_001))
        typealias Client = InnerTubeClients.TVDowngraded
        let userAgent = Client.userAgent.replacingOccurrences(of: "/", with: "\\/")
        try expectLines(
            onlyRequest(),
            """
            POST https://youtubei.googleapis.com/youtubei/v1/player
            Authorization: Bearer tv-token
            Content-Type: application/json
            User-Agent: \(Client.userAgent)
            X-Goog-Pageid: page-1
            X-YouTube-Client-Name: 7
            X-YouTube-Client-Version: \(Client.version)
            {"contentCheckOk":true,"context":{"client":{"clientName":"TVHTML5","clientVersion":"\(Client.version)","gl":"US","hl":"en","userAgent":"\(userAgent)"}},"playbackContext":{"contentPlaybackContext":{"html5Preference":"HTML5_PREF_WANTS","signatureTimestamp":20796001}},"racyCheckOk":true,"videoId":"vid"}
            """)
    }

    @Test("TV /player for the signed-in tracking URLs")
    func tvTrackingPlayer() async throws {
        let api = await makeAPI(token: "tv-token", pageId: "page-1")
        _ = await api.fetchAuthenticatedTrackingURLs(videoId: "vid")
        typealias Client = InnerTubeClients.TV
        try expectLines(
            onlyRequest(),
            """
            POST https://youtubei.googleapis.com/youtubei/v1/player
            Authorization: Bearer tv-token
            Content-Type: application/json
            X-Goog-Pageid: page-1
            X-YouTube-Client-Name: 7
            X-YouTube-Client-Version: \(Client.version)
            {"contentCheckOk":true,"context":{"client":{"clientName":"TVHTML5","clientVersion":"\(Client.version)","gl":"US","hl":"en","visitorData":"visitor-1"}},"playbackContext":{"contentPlaybackContext":{"html5Preference":"HTML5_PREF_WANTS","signatureTimestamp":20437}},"racyCheckOk":true,"videoId":"vid"}
            """)
    }

    @Test("WEB /browse, signed out, for the viewer's region")
    func webBrowse() async throws {
        let api = await makeAPI(region: "DE")
        _ = try? await api.fetchHomeRows()
        try expectLines(
            onlyRequest(),
            """
            POST https://www.youtube.com/youtubei/v1/browse?key=\(Self.webKey)
            Content-Type: application/json
            Origin: https://www.youtube.com
            X-YouTube-Client-Name: 1
            X-YouTube-Client-Version: \(InnerTubeClients.Web.version)
            {"browseId":"FEwhat_to_watch","context":{"client":{"clientName":"WEB","clientVersion":"\(InnerTubeClients.Web.version)","gl":"DE","hl":"en","utcOffsetMinutes":0,"visitorData":"visitor-1"}}}
            """)
    }

    @Test("WEB /search, for the viewer's region")
    func webSearch() async throws {
        let api = await makeAPI(region: "DE")
        _ = try? await api.search(query: "news")
        try expectLines(
            onlyRequest(),
            """
            POST https://www.youtube.com/youtubei/v1/search?key=\(Self.webKey)
            Content-Type: application/json
            Origin: https://www.youtube.com
            X-YouTube-Client-Name: 1
            X-YouTube-Client-Version: \(InnerTubeClients.Web.version)
            {"context":{"client":{"clientName":"WEB","clientVersion":"\(InnerTubeClients.Web.version)","gl":"DE","hl":"en","utcOffsetMinutes":0}},"query":"news"}
            """)
    }

    @Test("WEB /browse of the Live page, for the region asked for")
    func webBrowseLive() async throws {
        let api = await makeAPI()
        _ = try? await api.fetchLive(region: "DE")
        try expectLines(
            onlyRequest(),
            """
            POST https://www.youtube.com/youtubei/v1/browse?key=\(Self.webKey)
            Content-Type: application/json
            Origin: https://www.youtube.com
            X-YouTube-Client-Name: 1
            X-YouTube-Client-Version: \(InnerTubeClients.Web.version)
            {"browseId":"UC4R8DWoMoI7CAwX8_LjQHig","context":{"client":{"clientName":"WEB","clientVersion":"\(InnerTubeClients.Web.version)","gl":"DE","hl":"en","utcOffsetMinutes":0}}}
            """)
    }

    @Test("TV /browse, signed in: the account has a region of its own")
    func tvBrowseSignedIn() async throws {
        let api = await makeAPI(token: "tv-token", pageId: "page-1", region: "DE")
        _ = try? await api.fetchHomeRows()
        try expectLines(
            onlyRequest(),
            """
            POST https://youtubei.googleapis.com/youtubei/v1/browse
            Authorization: Bearer tv-token
            Content-Type: application/json
            X-Goog-Pageid: page-1
            X-YouTube-Client-Name: 7
            X-YouTube-Client-Version: \(InnerTubeClients.TV.version)
            {"browseId":"FEwhat_to_watch","context":{"client":{"clientName":"TVHTML5","clientVersion":"\(InnerTubeClients.TV.version)","gl":"US","hl":"en","utcOffsetMinutes":0,"visitorData":"visitor-1"}}}
            """)
    }

    @Test("TV request, signed out: none")
    func tvSignedOut() async throws {
        let api = await makeAPI(pageId: "page-1")
        await #expect(throws: APIError.self) { try await api.like(videoId: "vid") }
        #expect(GoldenURLProtocol.recorded().isEmpty)
    }

}
