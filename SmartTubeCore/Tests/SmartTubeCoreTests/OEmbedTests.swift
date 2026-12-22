import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - OEmbedTests
//
// Titles and channels are looked up at YouTube's oEmbed endpoint: "too many requests" pauses them all
// for an hour, a video that can't be embedded doesn't.

private actor Endpoint {
    private(set) var requests = 0
    private var status = 200

    func setStatus(_ status: Int) { self.status = status }

    func answer() -> (status: Int, data: Data)? {
        requests += 1
        return (status, Data("ok".utf8))
    }
}

@Suite("oEmbed lookups")
struct OEmbedTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    @Test("After \"too many requests\" nothing is asked for an hour")
    func pausesAfterTooManyRequests() async {
        let endpoint = Endpoint()
        let oEmbed = OEmbed { _ in await endpoint.answer() }
        await endpoint.setStatus(429)
        #expect(await oEmbed.answer(videoId: "a", timeout: 1, now: start) == nil)

        await endpoint.setStatus(200)
        #expect(await oEmbed.answer(videoId: "b", timeout: 1, now: start + 3599) == nil)
        #expect(await endpoint.requests == 1)
        #expect(await oEmbed.answer(videoId: "b", timeout: 1, now: start + 3600) == Data("ok".utf8))
        #expect(await endpoint.requests == 2)
    }

    @Test("A video that can't be embedded doesn't pause the others")
    func refusedVideoDoesNotPause() async {
        let endpoint = Endpoint()
        let oEmbed = OEmbed { _ in await endpoint.answer() }
        await endpoint.setStatus(401)
        #expect(await oEmbed.answer(videoId: "a", timeout: 1, now: start) == nil)

        await endpoint.setStatus(200)
        #expect(await oEmbed.answer(videoId: "b", timeout: 1, now: start) == Data("ok".utf8))
    }
}
