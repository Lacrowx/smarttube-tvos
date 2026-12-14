import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - SponsorBlockServiceTests (#67)
//
// fetchSegments keeps the API's own segment "UUID" as SponsorSegment.id (needed to vote on a segment), and
// reportIncorrect builds the voteOnSponsorTime request.

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [String: (statusCode: Int, body: Data)] = [:]
    nonisolated(unsafe) static var capturedURLs: [String: URL] = [:]
    nonisolated(unsafe) static var capturedMethods: [String: String] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /// Status code that makes the stub fail the request with a network error instead.
    static let networkFailure = -1

    override func startLoading() {
        let url = request.url?.absoluteString ?? ""
        for key in Self.responses.keys where url.contains(key) {
            Self.capturedURLs[key] = request.url
            Self.capturedMethods[key] = request.httpMethod
        }
        let match = Self.responses.filter { url.contains($0.key) }.max(by: { $0.key.count < $1.key.count })
        let (statusCode, body) = match.map { ($0.value.statusCode, $0.value.body) } ?? (200, Data("{}".utf8))
        if statusCode == Self.networkFailure {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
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

@Suite("SponsorBlockService (#67)", .serialized)
struct SponsorBlockServiceTests {

    private func makeService() -> SponsorBlockService {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        return SponsorBlockService(session: session)
    }

    @Test("fetchSegments parses the API's own segment UUID into apiUUID")
    func fetchSegmentsParsesApiUUID() async {
        let responseJSON: [[String: Any]] = [
            [
                "videoID": "testvid",
                "segments": [["segment": [10.0, 30.0], "category": "sponsor", "UUID": "abc123def456"]],
            ]
        ]
        let body = try! JSONSerialization.data(withJSONObject: responseJSON)
        StubURLProtocol.responses = ["skipSegments": (200, body)]
        let service = makeService()

        let segments = await service.fetchSegments(videoId: "testvid", categories: [.sponsor])

        #expect(segments?.count == 1)
        #expect(segments?.first?.apiUUID == "abc123def456")
        #expect(segments?.first?.start == 10.0)
        #expect(segments?.first?.end == 30.0)
    }

    @Test("fetchSegments leaves apiUUID nil when the API response omits it")
    func fetchSegmentsHandlesMissingUUID() async {
        let responseJSON: [[String: Any]] = [
            ["videoID": "testvid", "segments": [["segment": [10.0, 30.0], "category": "sponsor"]]]
        ]
        let body = try! JSONSerialization.data(withJSONObject: responseJSON)
        StubURLProtocol.responses = ["skipSegments": (200, body)]
        let service = makeService()

        let segments = await service.fetchSegments(videoId: "testvid", categories: [.sponsor])

        #expect(segments?.count == 1)
        #expect(segments?.first?.apiUUID == nil)
    }

    @Test("fetchSegments sends only a hash prefix and keeps only the requested video")
    func fetchSegmentsUsesHashPrefix() async throws {
        let responseJSON: [[String: Any]] = [
            ["videoID": "othervid", "segments": [["segment": [1.0, 2.0], "category": "sponsor"]]],
            ["videoID": "testvid", "segments": [["segment": [5.0, 9.0], "category": "hook"]]],
        ]
        let body = try JSONSerialization.data(withJSONObject: responseJSON)
        StubURLProtocol.responses = ["skipSegments": (200, body)]
        StubURLProtocol.capturedURLs = [:]
        let service = makeService()

        let segments = await service.fetchSegments(videoId: "testvid", categories: [.sponsor, .hook])

        #expect(segments?.map(\.category) == [.hook])
        let url = StubURLProtocol.capturedURLs["skipSegments"]
        #expect(url?.path == "/api/skipSegments/\(SponsorBlockService.hashPrefix(of: "testvid"))")
        #expect(url?.absoluteString.contains("testvid") == false)
    }

    @Test("fetchSegments answers no segments when the video is missing from a 200 or the API says 404")
    func fetchSegmentsNoData() async throws {
        let other = try JSONSerialization.data(withJSONObject: [["videoID": "othervid", "segments": []]])
        let service = makeService()

        StubURLProtocol.responses = ["skipSegments": (200, other)]
        #expect(await service.fetchSegments(videoId: "testvid", categories: [.sponsor]) == [])

        StubURLProtocol.responses = ["skipSegments": (404, Data("Not Found".utf8))]
        #expect(await service.fetchSegments(videoId: "testvid", categories: [.sponsor]) == [])
    }

    @Test(
        "fetchSegments returns nil when the lookup fails",
        arguments: [
            (StubURLProtocol.networkFailure, "[]"), (429, "[]"), (500, "[]"), (503, "[]"), (200, "not json"),
            (200, "{}"),
        ])
    func fetchSegmentsFailure(statusCode: Int, body: String) async {
        StubURLProtocol.responses = ["skipSegments": (statusCode, Data(body.utf8))]
        let service = makeService()

        #expect(await service.fetchSegments(videoId: "testvid", categories: [.sponsor]) == nil)
    }

    // MARK: - DeArrow

    private func makeDeArrow() -> DeArrowService {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return DeArrowService(session: URLSession(configuration: config))
    }

    @Test("fetchBranding parses a 200 and answers empty branding for a 404")
    func fetchBrandingNoData() async throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "othervid": ["titles": [["title": "Not ours", "original": false, "votes": 1, "locked": false]]],
            "testvid": ["titles": [["title": "Community title", "original": false, "votes": 1, "locked": false]]],
        ])
        let service = makeDeArrow()

        StubURLProtocol.responses = ["branding": (200, body)]
        #expect(await service.fetchBranding(videoId: "testvid")?.title == "Community title")

        StubURLProtocol.responses = ["branding": (404, Data())]
        let empty = try #require(await service.fetchBranding(videoId: "testvid"))
        #expect(empty.title == nil)
        #expect(empty.thumbnailTimestamp == nil)
    }

    @Test(
        "fetchBranding returns nil when the lookup fails",
        arguments: [(StubURLProtocol.networkFailure, "{}"), (429, "{}"), (502, "{}"), (200, "not json")])
    func fetchBrandingFailure(statusCode: Int, body: String) async {
        StubURLProtocol.responses = ["branding": (statusCode, Data(body.utf8))]

        #expect(await makeDeArrow().fetchBranding(videoId: "testvid") == nil)
    }

    @Test("fetchBranding sends only a hash prefix of the video ID, never the ID")
    func fetchBrandingSendsHashPrefix() async throws {
        StubURLProtocol.responses = ["branding": (200, Data("{}".utf8))]

        let empty = try #require(await makeDeArrow().fetchBranding(videoId: "dQw4w9WgXcQ"))

        let url = try #require(StubURLProtocol.capturedURLs["branding"])
        #expect(url.absoluteString == "https://sponsor.ajay.app/api/branding/5f6b")
        #expect(empty.title == nil, "A response without the video means no branding")
    }

    @Test("hashPrefix is the first 4 hex characters of the video ID's SHA-256")
    func hashPrefixMatchesSHA256() {
        // printf dQw4w9WgXcQ | shasum -a 256 starts with "5f6b"
        #expect(SponsorBlockService.hashPrefix(of: "dQw4w9WgXcQ") == "5f6b")
    }

}
