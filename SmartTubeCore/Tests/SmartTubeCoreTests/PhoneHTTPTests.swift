import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Phone page requests")
struct PhoneHTTPTests {
    private func parse(_ text: String) -> PhoneHTTPRequest.ParseResult { PhoneHTTPRequest.parse(Data(text.utf8)) }

    private func request(_ text: String) throws -> PhoneHTTPRequest {
        guard case .request(let request) = parse(text) else { throw APIError.unavailable("not a request") }
        return request
    }

    @Test("The start of an HTTPS connection is refused at once")
    func httpsAttempt() {
        #expect(PhoneHTTPRequest.parse(Data([0x16, 0x03, 0x01, 0x02, 0x00, 0x01])) == .invalid)
    }

    @Test("Reads the path, the query, the headers by lowercased name and the body")
    func wholeRequest() throws {
        let request = try request(
            "POST /api/settings?a=1%202 HTTP/1.1\r\nHost: 192.168.1.5:8899\r\nX-Key: abc\r\nContent-Length: 4\r\n\r\n{\"a\""
        )
        #expect(request.method == "POST")
        #expect(request.path == "/api/settings")
        #expect(request.query == ["a": "1 2"])
        #expect(request.headers["x-key"] == "abc")
        #expect(request.body == Data("{\"a\"".utf8))
    }

    @Test(
        "Waits for the rest of the header and of the body",
        arguments: ["GET / HTTP/1.1\r\nHost: x\r\n", "POST / HTTP/1.1\r\nContent-Length: 5\r\n\r\nabcd"])
    func incomplete(text: String) {
        #expect(parse(text) == .incomplete)
    }

    @Test(
        "Refuses what isn't a request, and bodies that are too long",
        arguments: [
            "\r\n\r\n", "GET http://a/ HTTP/1.1\r\n\r\n", "GET / HTTP/1.1\r\nnonsense\r\n\r\n",
            "POST / HTTP/1.1\r\nContent-Length: 1048577\r\n\r\n", "POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n",
        ])
    func invalid(text: String) {
        #expect(parse(text) == .invalid)
    }

    @Test("Refuses a header without end")
    func endlessHeader() {
        #expect(parse(String(repeating: "A", count: 16 * 1024 + 1)) == .invalid)
    }

    @Test(
        "Only a private address is a host to answer for",
        arguments: [
            ("192.168.1.5:8899", true), ("10.0.0.2", true), ("evil.example:8899", false), ("8.8.8.8:8899", false),
            ("192.168.1.5.evil.example", false), ("", false),
        ])
    func host(name: String, isAnswered: Bool) throws {
        #expect(try request("GET / HTTP/1.1\r\nHost: \(name)\r\n\r\n").isForPrivateAddress == isAnswered)
    }
}
