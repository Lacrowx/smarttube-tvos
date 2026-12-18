import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - DeArrowLookupTests
//
// The cards and the player ask `DeArrowService.branding(for:)` for the same videos, often at the
// same time: one request each, an answer that outlives the launch, and a fresh one after hours.

private final class BrandingStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var title = ""
    nonisolated(unsafe) static var requests = 0

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.requests += 1
        let submission: [String: Any] = ["title": Self.title, "original": false, "votes": 1, "locked": false]
        let body = try? JSONSerialization.data(withJSONObject: ["aaaaaaaaaaa": ["titles": [submission]]])
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: Self.status, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("DeArrow lookups are shared and remembered", .serialized)
struct DeArrowLookupTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private let hour = 3600.0
    private let session: URLSession

    init() {
        BrandingStubURLProtocol.status = 200
        BrandingStubURLProtocol.title = "First"
        BrandingStubURLProtocol.requests = 0
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BrandingStubURLProtocol.self]
        session = URLSession(configuration: configuration)
    }

    @Test("A card's title and thumbnail asking together send one request")
    func oneRequest() async {
        let service = DeArrowService(session: session)
        #expect(service.cached("aaaaaaaaaaa") == nil)

        async let title = service.branding(for: "aaaaaaaaaaa")
        async let thumbnail = service.branding(for: "aaaaaaaaaaa")
        #expect(await [title?.title, thumbnail?.title] == ["First", "First"])

        #expect(await service.branding(for: "aaaaaaaaaaa")?.title == "First")
        #expect(service.cached("aaaaaaaaaaa")?.title == "First")
        #expect(BrandingStubURLProtocol.requests == 1)
    }

    @Test("An answer is looked up again after four hours; a failed lookup keeps the old one")
    func refreshes() async {
        let service = DeArrowService(session: session)
        _ = await service.branding(for: "aaaaaaaaaaa", now: start)
        BrandingStubURLProtocol.title = "Second"
        #expect(await service.branding(for: "aaaaaaaaaaa", now: start + 3 * hour)?.title == "First")

        BrandingStubURLProtocol.status = 503
        #expect(await service.branding(for: "aaaaaaaaaaa", now: start + 5 * hour)?.title == "First")

        BrandingStubURLProtocol.status = 200
        #expect(await service.branding(for: "aaaaaaaaaaa", now: start + 5 * hour)?.title == "Second")
    }

    @Test("Saved answers show at once at the next launch, for a week")
    func saves() async {
        let file = FileManager.default.temporaryDirectory.appending(path: "dearrow-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let service = DeArrowService(session: session, file: file, now: start)
        _ = await service.branding(for: "aaaaaaaaaaa", now: start)
        await service.save()

        let nextLaunch = DeArrowService(session: session, file: file, now: start + 6 * 24 * hour)
        #expect(nextLaunch.cached("aaaaaaaaaaa")?.title == "First")
        let muchLater = DeArrowService(session: session, file: file, now: start + 8 * 24 * hour)
        #expect(muchLater.cached("aaaaaaaaaaa") == nil)
    }

    @Test("DeArrow's mark for words that keep their capitals isn't shown")
    func formattingMark() async {
        BrandingStubURLProtocol.title = ">NASA's plan to play modded >Balatro, 5 > 3"
        let service = DeArrowService(session: session)
        #expect(
            await service.branding(for: "aaaaaaaaaaa")?.title == "NASA's plan to play modded Balatro, 5 > 3")
    }
}
