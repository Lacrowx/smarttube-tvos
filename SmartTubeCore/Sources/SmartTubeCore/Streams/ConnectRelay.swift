import Foundation
import Network
import os

private let relayLog = Logger(subsystem: appSubsystem, category: "ConnectRelay")

/// A session through the relay, closed once the relay and every request using it let go of it:
/// starting a request on a closed URLSession crashes the app.
public final class RelaySession: Sendable {
    private let session: URLSession

    init(_ session: URLSession) { self.session = session }

    deinit { session.finishTasksAndInvalidate() }

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }

    public func streamedResponse(for request: URLRequest) async throws -> StreamedResponse {
        try await session.streamedResponse(for: request)
    }
}

/// A loopback HTTP `CONNECT` proxy for what URLSession can't be told: to use IPv4 only, or to stay off HTTP/3.
/// A session that goes through it (`session()`) reaches YouTube over TCP, while every other request keeps the
/// system's choice. Only YouTube's hosts are relayed.
public final class ConnectRelay: @unchecked Sendable {

    /// For the stream servers, where a connection that breaks must not take player requests with it.
    public static let streams = ConnectRelay(ipv4Only: false)
    public static let ipv4Streams = ConnectRelay(ipv4Only: true)

    static let allowedHostSuffixes = [".youtube.com", ".googleapis.com", ".googlevideo.com"]
    /// Who cancels a request that waited this long gave up on its connection: AVPlayer drops a segment after about
    /// 5 s without a byte. A jump in the video cancels sooner.
    static let silence: Duration = .seconds(3)

    private let ipv4Only: Bool
    private let now: @Sendable () -> ContinuousClock.Instant
    private let lock = NSLock()
    private var listener: NWListener?
    private var relaySession: RelaySession?
    /// The running start, so callers that arrive meanwhile share its listener.
    private var starting: Task<RelaySession?, Never>?

    /// A relay of its own, for connections no other request shares; `reset` it once done.
    public convenience init(ipv4Only: Bool) { self.init(ipv4Only: ipv4Only, now: { .now }) }

    init(ipv4Only: Bool, now: @escaping @Sendable () -> ContinuousClock.Instant) {
        self.ipv4Only = ipv4Only
        self.now = now
    }

    /// A session whose requests go through the relay, started on first use and again after
    /// the listener died (`reset`). Nil when the relay can't listen.
    public func session(configuration: URLSessionConfiguration) async -> RelaySession? {
        let (session, start): (RelaySession?, Task<RelaySession?, Never>?) = lock.withLock {
            if let relaySession { return (relaySession, nil) }
            if let starting { return (nil, starting) }
            let task = Task { await self.startSession(configuration: configuration) }
            starting = task
            return (nil, task)
        }
        if let session { return session }
        return await start?.value
    }

    /// Stops the listener and its session; the next `session` starts new ones.
    public func reset() {
        let listener = lock.withLock {
            defer {
                self.listener = nil
                relaySession = nil
            }
            return self.listener
        }
        listener?.cancel()
    }

    /// The response to `request` with its body while it arrives. URLSession keeps using a connection that went
    /// silent, so one a request waited for in vain is given up: the next request opens another.
    public func streamedResponse(
        for request: URLRequest, configuration: URLSessionConfiguration = .ephemeral
    ) async throws -> StreamedResponse {
        do {
            return try await response(to: request, configuration: configuration)
        } catch let error where !Task.isCancelled && (error as? URLError)?.code != .timedOut {
            // The relay may have lost its listener while the app was suspended.
            reset()
            return try await response(to: request, configuration: configuration)
        }
    }

    private func response(
        to request: URLRequest, configuration: URLSessionConfiguration
    ) async throws -> StreamedResponse {
        guard let session = await session(configuration: configuration) else {
            throw URLError(.cannotConnectToHost)
        }
        let response = try await givingUpSilent(session) { try await session.streamedResponse(for: request) }
        return StreamedResponse(
            head: response.head,
            body: AsyncThrowingStream {
                var pieces = response.body.makeAsyncIterator()
                return try await self.givingUpSilent(session) { try await pieces.next() }
            })
    }

    private func givingUpSilent<Value>(
        _ session: RelaySession, _ wait: () async throws -> Value
    ) async throws -> Value {
        let start = now()
        do {
            let value = try await wait()
            // The body of a cancelled request ends without an error.
            if Task.isCancelled, start.duration(to: now()) >= Self.silence { drop(session) }
            return value
        } catch {
            let isSilent = Task.isCancelled && start.duration(to: now()) >= Self.silence
            if isSilent || (error as? URLError)?.code == .timedOut { drop(session) }
            throw error
        }
    }

    /// Resets the relay unless another request has already replaced `session`. What still arrives through it goes on.
    private func drop(_ session: RelaySession) {
        guard lock.withLock({ relaySession === session }) else { return }
        relayLog.notice("a connection went silent: the next request opens another")
        reset()
    }

    private func startSession(configuration: URLSessionConfiguration) async -> RelaySession? {
        let listener = await start()
        let session = listener?.port.map { port in
            let configuration = configuration.copy() as? URLSessionConfiguration ?? configuration
            configuration.proxyConfigurations = [
                ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: port))
            ]
            return RelaySession(URLSession(configuration: configuration))
        }
        lock.withLock {
            self.listener = listener
            relaySession = session
            starting = nil
        }
        return session
    }

    private func start() async -> NWListener? {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        guard let listener = try? NWListener(using: parameters, on: .any) else { return nil }
        listener.newConnectionHandler = { [ipv4Only] connection in Self.accept(connection, ipv4Only: ipv4Only) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            relayLog.notice("relay listener: \(String(describing: state), privacy: .public)")
            guard let listener else { return }
            switch state {
            case .failed, .cancelled: self?.forget(listener)
            default: break
            }
        }
        // NWListener requires a dispatch queue.
        listener.start(queue: .global(qos: .userInitiated))
        for _ in 0..<40 where (listener.port?.rawValue ?? 0) == 0 {
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard let port = listener.port, port.rawValue != 0 else {
            listener.cancel()
            relayLog.error("relay could not listen")
            return nil
        }
        relayLog.notice("relay listening on \(port.rawValue)")
        return listener
    }

    /// The listener died (a suspended app's sockets can be reclaimed): drops it and its
    /// session, so the next `session` starts a new relay.
    private func forget(_ dead: NWListener) {
        lock.withLock {
            guard listener === dead else { return }
            listener = nil
            relaySession = nil
        }
        dead.cancel()
    }

    // MARK: Relaying

    private static func accept(_ client: NWConnection, ipv4Only: Bool) {
        client.start(queue: .global(qos: .userInitiated))
        receiveHeader(from: client, buffer: []) { connect(client, to: $0, port: $1, ipv4Only: ipv4Only) }
    }

    /// Reads until the `CONNECT` header is complete (it may arrive in more than one piece).
    private static func receiveHeader(
        from client: NWConnection, buffer: [UInt8],
        connect: @escaping @Sendable (_ host: String, _ port: UInt16) -> Void
    ) {
        let limit = LoopbackHTTPRequest.maximumHeaderBytes
        client.receive(minimumIncompleteLength: 1, maximumLength: limit) { data, _, done, error in
            let bytes = buffer + (data.map { [UInt8]($0) } ?? [])
            switch connectTarget(bytes) {
            case .target(let host, let port):
                connect(host, port)
            case .incomplete where !done && error == nil:
                receiveHeader(from: client, buffer: bytes, connect: connect)
            default:
                reply("HTTP/1.1 403 Forbidden\r\n\r\n", to: client, thenClose: true)
            }
        }
    }

    private static func connect(
        _ client: NWConnection, to host: String, port: UInt16, ipv4Only: Bool
    ) {
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = ipv4Only ? .v4 : .any
        }
        guard let port = NWEndpoint.Port(rawValue: port) else {
            reply("HTTP/1.1 400 Bad Request\r\n\r\n", to: client, thenClose: true)
            return
        }
        let upstream = NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters)
        upstream.stateUpdateHandler = { state in
            switch state {
            case .ready:
                upstream.stateUpdateHandler = nil
                reply("HTTP/1.1 200 Connection Established\r\n\r\n", to: client, thenClose: false)
                pipe(from: client, to: upstream)
                pipe(from: upstream, to: client)
            case .waiting(let error), .failed(let error):
                // `.waiting`: no route; the request fails rather than waits.
                upstream.stateUpdateHandler = nil
                relayLog.error("\(host, privacy: .public): \(error.localizedDescription, privacy: .public)")
                upstream.cancel()
                reply("HTTP/1.1 502 Bad Gateway\r\n\r\n", to: client, thenClose: true)
            default:
                break
            }
        }
        upstream.start(queue: .global(qos: .userInitiated))
    }

    private static func pipe(from source: NWConnection, to destination: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, done, error in
            guard let data, !data.isEmpty else {
                if done || error != nil { close(source, destination) } else { pipe(from: source, to: destination) }
                return
            }
            destination.send(
                content: data,
                completion: .contentProcessed { sendError in
                    if done || error != nil || sendError != nil {
                        close(source, destination)
                    } else {
                        pipe(from: source, to: destination)
                    }
                })
        }
    }

    private static func close(_ first: NWConnection, _ second: NWConnection) {
        first.cancel()
        second.cancel()
    }

    private static func reply(_ text: String, to client: NWConnection, thenClose: Bool) {
        client.send(
            content: Data(text.utf8),
            completion: .contentProcessed { _ in if thenClose { client.cancel() } })
    }

    // MARK: Parsing

    enum ConnectHeader: Equatable {
        /// The header has not ended yet: read more.
        case incomplete
        case target(host: String, port: UInt16)
        /// Not a `CONNECT`, or to a host the relay doesn't serve.
        case refused
    }

    /// What a client's `CONNECT host:port HTTP/1.1` header asks for.
    static func connectTarget(_ bytes: [UInt8]) -> ConnectHeader {
        let end: [UInt8] = [13, 10, 13, 10]
        guard bytes.count >= 4,
            let headerEnd = bytes.indices.dropLast(3).first(where: { bytes[$0..<$0 + 4].elementsEqual(end) })
        else {
            return bytes.count > LoopbackHTTPRequest.maximumHeaderBytes ? .refused : .incomplete
        }
        guard let text = String(bytes: bytes[..<headerEnd], encoding: .utf8),
            let requestLine = text.components(separatedBy: "\r\n").first
        else { return .refused }
        let parts = requestLine.split(separator: " ")
        guard parts.count == 3, parts[0] == "CONNECT" else { return .refused }
        let authority = parts[1].split(separator: ":")
        guard authority.count == 2, let port = UInt16(authority[1]) else { return .refused }
        let host = authority[0].lowercased()
        guard allowedHostSuffixes.contains(where: { ".\(host)".hasSuffix($0) }) else { return .refused }
        return .target(host: host, port: port)
    }
}
