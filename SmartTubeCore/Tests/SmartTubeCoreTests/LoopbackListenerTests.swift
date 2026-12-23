import Foundation
import Network
import Testing

@testable import SmartTubeCore

@Suite("Listening on this device", .timeLimit(.minutes(1)))
struct LoopbackListenerTests {
    private func parsed(_ bytes: [UInt8]) -> LoopbackHTTPRequest.ParseResult? {
        let result = LoopbackHTTPRequest.parse(bytes)
        return result == .incomplete ? nil : result
    }

    private struct Connection {
        let client: NWConnection
        let server: NWConnection
        let listener: NWListener

        func close() {
            client.cancel()
            server.cancel()
            listener.cancel()
        }
    }

    /// Both ends of a connection to a listener of its own.
    private func connection() async throws -> Connection {
        let listener = try #require(NWListener.loopback())
        let (accepted, accept) = AsyncStream.makeStream(of: NWConnection.self)
        listener.newConnectionHandler = { accept.yield($0) }
        let port = try #require(await listener.startListening { _ in }.value)
        let client = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        client.start(queue: .global())
        let server = try #require(await accepted.first { _ in true })
        server.start(queue: .global())
        return Connection(client: client, server: server, listener: listener)
    }

    @Test("A header that arrives in two pieces is read whole")
    func twoPieces() async throws {
        let connection = try await connection()
        defer { connection.close() }
        let (firstPieces, firstPiece) = AsyncStream.makeStream(of: Void.self)
        async let header = connection.server.receiveHeader { bytes in
            firstPiece.yield()
            return parsed(bytes)
        }
        connection.client.send(content: Data("GET /a HTTP/1.1\r\nRange: by".utf8), completion: .idempotent)
        for await _ in firstPieces { break }
        connection.client.send(content: Data("tes=0-9\r\n\r\n".utf8), completion: .idempotent)
        #expect(await header == .request(LoopbackHTTPRequest(method: "GET", path: "/a", range: "bytes=0-9")))
    }

    @Test("A connection that ends before its header does has none")
    func endsEarly() async throws {
        let connection = try await connection()
        defer { connection.close() }
        connection.client.send(content: Data("GET /a".utf8), isComplete: true, completion: .idempotent)
        connection.client.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
        #expect(await connection.server.receiveHeader(parsed) == nil)
    }

    @Test("Nobody waits for a listener cancelled as soon as it started")
    func cancelledAtOnce() async throws {
        for _ in 0..<50 {
            let listener = try #require(NWListener.loopback())
            listener.newConnectionHandler = { $0.cancel() }
            let listening = listener.startListening { _ in }
            listener.cancel()
            _ = await listening.value
        }
    }
}
