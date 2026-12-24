import Foundation
import Testing

@testable import SmartTubeCore

/// Sends the headers and a first piece, and the rest when the test says so.
private final class PiecewiseStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var running: PiecewiseStubURLProtocol?
    nonisolated(unsafe) static var wasStopped = false

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.lastPathComponent != "unreachable" else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        Self.running = self
        // Without a type, URLSession holds small pieces back to guess one.
        let fields = ["Content-Type": "video/mp2t"]
        guard let response = HTTPURLResponse(url: url, statusCode: 206, httpVersion: "HTTP/1.1", headerFields: fields)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        guard url.lastPathComponent != "large" else { return sendLargeBody() }
        client?.urlProtocol(self, didLoad: Data("first ".utf8))
    }

    private func sendLargeBody() {
        for _ in 0..<8 { client?.urlProtocol(self, didLoad: Data(count: 1 << 20)) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() { Self.wasStopped = true }

    func finish() {
        client?.urlProtocol(self, didLoad: Data("second".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("Streamed responses", .serialized, .timeLimit(.minutes(1)))
struct StreamedResponseTests {
    private let session: URLSession

    init() {
        PiecewiseStubURLProtocol.running = nil
        PiecewiseStubURLProtocol.wasStopped = false
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PiecewiseStubURLProtocol.self]
        session = URLSession(configuration: configuration)
    }

    private func request(_ name: String) throws -> URLRequest {
        URLRequest(url: try #require(URL(string: "https://example.invalid/\(name)")))
    }

    @Test("The first piece is there before the download is over")
    func piecesArriveOneByOne() async throws {
        let response = try await session.streamedResponse(for: request("segment"))
        #expect(response.head.statusCode == 206)

        var pieces = response.body.makeAsyncIterator()
        var text = String(bytes: try #require(try await pieces.next()), encoding: .utf8)
        #expect(text == "first ")

        try #require(PiecewiseStubURLProtocol.running).finish()
        text = String(bytes: try #require(try await pieces.next()), encoding: .utf8)
        #expect(text == "second")
        #expect(try await pieces.next() == nil)
    }

    @Test("A download waits once 4 MB are unread, and goes on once they are below that")
    func unreadBytes() {
        var unread = UnreadBytes()
        #expect(unread.add(3 << 20) == nil)
        #expect(unread.add(2 << 20) == true)
        #expect(unread.add(1 << 20) == nil)
        #expect(unread.add(-(2 << 20)) == nil)
        #expect(unread.add(-1) == false)
        #expect(unread.add(-(1 << 20)) == nil)
    }

    @Test("A body larger than that comes whole")
    func largeBody() async throws {
        let response = try await session.streamedResponse(for: request("large"))
        var length = 0
        for try await piece in response.body { length += piece.count }
        #expect(length == 8 << 20)
    }

    @Test("Letting go of an unread body ends the download")
    func droppedBody() async throws {
        _ = try await session.streamedResponse(for: request("segment"))
        while !PiecewiseStubURLProtocol.wasStopped { await Task.yield() }
    }

    @Test("A server that can't be reached is an error before any header")
    func unreachable() async throws {
        let request = try request("unreachable")
        await #expect(throws: URLError.self) { try await session.streamedResponse(for: request) }
    }

    @Test("Who reads the body ends the download by being cancelled")
    func cancelledReader() async throws {
        let response = try await session.streamedResponse(for: request("segment"))
        let (firstPiece, arrived) = AsyncStream.makeStream(of: Void.self)
        let reader = Task {
            for try await _ in response.body { arrived.yield() }
        }
        for await _ in firstPiece { break }
        reader.cancel()
        _ = await reader.result
        while !PiecewiseStubURLProtocol.wasStopped { await Task.yield() }
    }

    @Test("A caller cancelled before the start gets an error, and doesn't wait")
    func cancelledBeforeTheStart() async throws {
        let request = try request("segment")
        let session = session
        let download = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await session.streamedResponse(for: request).head.statusCode
        }
        download.cancel()
        await #expect(throws: (any Error).self) { try await download.value }
    }
}
