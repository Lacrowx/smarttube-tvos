import Foundation
import Testing
import os

@testable import SmartTubeCore

@Suite("Relay CONNECT header")
struct ConnectRelayHeaderTests {

    private func target(_ header: String) -> ConnectRelay.ConnectHeader {
        ConnectRelay.connectTarget(Array(header.utf8))
    }

    @Test("A CONNECT to a YouTube host is relayed")
    func youTubeHost() {
        #expect(
            target("CONNECT www.youtube.com:443 HTTP/1.1\r\nHost: www.youtube.com:443\r\n\r\n")
                == .target(host: "www.youtube.com", port: 443))
        #expect(
            target("CONNECT youtubei.googleapis.com:443 HTTP/1.1\r\n\r\n")
                == .target(host: "youtubei.googleapis.com", port: 443))
        #expect(
            target("CONNECT rr4---sn-aaaa.googlevideo.com:443 HTTP/1.1\r\n\r\n")
                == .target(host: "rr4---sn-aaaa.googlevideo.com", port: 443))
    }

    @Test("A header without its blank line is read further")
    func incomplete() {
        #expect(target("CONNECT www.youtube.com:443 HTTP/1.1\r\n") == .incomplete)
    }

    @Test("Other hosts and other methods are refused")
    func refused() {
        #expect(target("CONNECT example.com:443 HTTP/1.1\r\n\r\n") == .refused)
        #expect(target("CONNECT notyoutube.com:443 HTTP/1.1\r\n\r\n") == .refused)
        #expect(target("GET / HTTP/1.1\r\nHost: www.youtube.com\r\n\r\n") == .refused)
        #expect(target("CONNECT www.youtube.com HTTP/1.1\r\n\r\n") == .refused)
    }
}

@Suite("Relay sessions")
struct ConnectRelaySessionTests {

    @Test("A request that starts after another one reset the relay fails, without a crash")
    func requestAfterReset() async throws {
        let relay = ConnectRelay(ipv4Only: true)
        let session = try #require(await relay.session(configuration: .ephemeral))
        relay.reset()

        let request = URLRequest(url: try #require(URL(string: "https://relay.invalid/")))
        await #expect(throws: URLError.self) { try await session.data(for: request) }
    }

    @Test("A network change replaces the stream servers' connections")
    func networkChange() async throws {
        let api = InnerTubeAPI(authToken: nil, session: .shared)
        let before = try #require(await ConnectRelay.streams.session(configuration: .ephemeral))
        for _ in 0..<2 { await api.networkPathChanged(isSatisfied: true, hasIPv6: true, hasIPv4: true) }
        #expect(await ConnectRelay.streams.session(configuration: .ephemeral) !== before)
    }
}

/// Answers up to a point, then never again.
private final class SilentURLProtocol: URLProtocol, @unchecked Sendable {
    /// Whether the headers and a first piece still come.
    static let answers = OSAllocatedUnfairLock(initialState: false)
    static let started = AsyncStream<Void>.makeStream()

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if Self.answers.withLock({ $0 }), let url = request.url,
            let head = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "video/mp4"])
        {
            client?.urlProtocol(self, didReceive: head, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("piece".utf8))
        }
        Self.started.continuation.yield()
    }

    override func stopLoading() {}
}

@Suite("Relay connections that go silent", .serialized, .timeLimit(.minutes(1)))
struct ConnectRelaySilenceTests {
    private let time = OSAllocatedUnfairLock(initialState: ContinuousClock.now)
    private let clockReads = AsyncStream<Void>.makeStream()
    private let relay: ConnectRelay
    private let configuration: URLSessionConfiguration
    private let request: URLRequest

    init() throws {
        let (time, clockRead) = (time, clockReads.continuation)
        relay = ConnectRelay(
            ipv4Only: false,
            now: {
                defer { clockRead.yield() }
                return time.withLock { $0 }
            })
        configuration = .ephemeral
        configuration.protocolClasses = [SilentURLProtocol.self]
        request = URLRequest(url: try #require(URL(string: "https://rr1.googlevideo.com/videoplayback")))
    }

    private func pass(_ duration: Duration) { time.withLock { $0 = $0.advanced(by: duration) } }

    private func requestStarted() async {
        for await _ in SilentURLProtocol.started.stream { return }
    }

    @Test(
        "A request given up after a long wait takes its connection with it; one cancelled soon doesn't",
        arguments: [(Duration.seconds(5), true), (.seconds(1), false)])
    func cancelled(after wait: Duration, isReplaced: Bool) async throws {
        SilentURLProtocol.answers.withLock { $0 = false }
        let before = try #require(await relay.session(configuration: configuration))
        let waiting = Task { try await relay.streamedResponse(for: request, configuration: configuration) }
        await requestStarted()
        pass(wait)
        waiting.cancel()
        await #expect(throws: (any Error).self) { try await waiting.value }
        #expect((await relay.session(configuration: configuration) !== before) == isReplaced)
        relay.reset()
    }

    @Test("So does one whose body stops arriving")
    func silentBody() async throws {
        SilentURLProtocol.answers.withLock { $0 = true }
        let before = try #require(await relay.session(configuration: configuration))
        let reading = Task {
            for try await _ in try await relay.streamedResponse(for: request, configuration: configuration).body {}
        }
        await requestStarted()
        // The waits for the head, for the piece that comes and for the one that doesn't each begin with a look at the
        // clock.
        var waits = 0
        for await _ in clockReads.stream {
            waits += 1
            if waits == 3 { break }
        }
        pass(.seconds(5))
        reading.cancel()
        _ = try? await reading.value
        #expect(await relay.session(configuration: configuration) !== before)
        relay.reset()
    }

    @Test("A request that times out takes its connection with it")
    func timedOut() async throws {
        SilentURLProtocol.answers.withLock { $0 = false }
        let before = try #require(await relay.session(configuration: configuration))
        var request = request
        request.timeoutInterval = 0.1
        await #expect(throws: URLError.self) {
            try await relay.streamedResponse(for: request, configuration: configuration)
        }
        await requestStarted()
        #expect(await relay.session(configuration: configuration) !== before)
        relay.reset()
    }
}
