import Foundation
import SmartTubeCore
import Testing

@testable import SmartTubeTV

@Suite("The player's connections")
struct MediaHTTPTests {
    private func request(body: Data?) throws -> URLRequest {
        var request = URLRequest(url: try #require(URL(string: "https://rr1.googlevideo.com/videoplayback")))
        request.httpBody = body
        return request
    }

    @Test("A request for a SABR segment stays off HTTP/3, whichever IP version it needs")
    func segmentRequest() throws {
        let request = try request(body: Data("segment".utf8))
        #expect(URLSessionMediaHTTP.relay(for: request, overIPv4: false) === ConnectRelay.streams)
        #expect(URLSessionMediaHTTP.relay(for: request, overIPv4: true) === ConnectRelay.ipv4Streams)
    }

    @Test("A file's address is loaded as the system chooses, unless only IPv4 is served")
    func fileRequest() throws {
        let request = try request(body: nil)
        #expect(URLSessionMediaHTTP.relay(for: request, overIPv4: false) == nil)
        #expect(URLSessionMediaHTTP.relay(for: request, overIPv4: true) === ConnectRelay.ipv4Streams)
    }
}
