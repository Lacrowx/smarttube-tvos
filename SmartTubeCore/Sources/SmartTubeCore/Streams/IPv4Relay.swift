import Foundation
import Network
import os

private let relayLog = Logger(subsystem: appSubsystem, category: "IPv4Relay")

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

/// A loopback HTTP `CONNECT` proxy that dials out over IPv4 only.
///
/// URLSession can't be told which IP version to use. A session that goes through this relay
/// (`session()`) reaches YouTube over IPv4, while every other request keeps the system's
/// choice, which on a dual-stack network is usually IPv6. Only YouTube's hosts are relayed.
public final class IPv4Relay: @unchecked Sendable {

    /// For the stream servers, where a connection that breaks must not take player requests with it.
    public static let streams = IPv4Relay()

    static let allowedHostSuffixes = [".youtube.com", ".googleapis.com", ".googlevideo.com"]

    private let lock = NSLock()
    private var listener: NWListener?
    private var relaySession: RelaySession?
    /// The running start, so callers that arrive meanwhile share its listener.
    private var starting: Task<RelaySession?, Never>?

    /// A relay of its own, for connections no other request shares; `reset` it once done.
    public init() {}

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
        listener.newConnectionHandler = { connection in Self.accept(connection) }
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

    private static func accept(_ client: NWConnection) {
        client.start(queue: .global(qos: .userInitiated))
        receiveHeader(from: client, buffer: [])
    }

    /// Reads until the `CONNECT` header is complete (it may arrive in more than one piece).
    private static func receiveHeader(from client: NWConnection, buffer: [UInt8]) {
        let limit = LoopbackHTTPRequest.maximumHeaderBytes
        client.receive(minimumIncompleteLength: 1, maximumLength: limit) { data, _, done, error in
            let bytes = buffer + (data.map { [UInt8]($0) } ?? [])
            switch connectTarget(bytes) {
            case .target(let host, let port):
                connect(client, to: host, port: port)
            case .incomplete where !done && error == nil:
                receiveHeader(from: client, buffer: bytes)
            default:
                reply("HTTP/1.1 403 Forbidden\r\n\r\n", to: client, thenClose: true)
            }
        }
    }

    private static func connect(_ client: NWConnection, to host: String, port: UInt16) {
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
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
                // `.waiting`: no IPv4 route; the request fails rather than waits.
                upstream.stateUpdateHandler = nil
                relayLog.error("\(host, privacy: .public) over IPv4: \(error.localizedDescription, privacy: .public)")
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
