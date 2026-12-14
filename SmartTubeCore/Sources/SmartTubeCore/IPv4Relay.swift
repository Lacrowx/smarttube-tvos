import Foundation
import Network
import os

private let relayLog = Logger(subsystem: appSubsystem, category: "IPv4Relay")

/// A loopback HTTP `CONNECT` proxy that dials out over IPv4 only.
///
/// URLSession can't be told which IP version to use. A session that goes through this relay
/// (`session()`) reaches YouTube over IPv4, while every other request keeps the system's
/// choice, which on a dual-stack network is usually IPv6. Only YouTube's hosts are relayed.
final class IPv4Relay: @unchecked Sendable {

    static let allowedHostSuffixes = [".youtube.com", ".googleapis.com"]

    private let lock = NSLock()
    private var listener: NWListener?
    private var relaySession: URLSession?

    /// A session whose requests go through the relay, started on first use. Nil when the
    /// relay can't listen.
    func session(configuration: URLSessionConfiguration) async -> URLSession? {
        if let session = lock.withLock({ relaySession }) { return session }
        guard let port = await start() else { return nil }
        let configuration = configuration.copy() as? URLSessionConfiguration ?? configuration
        configuration.proxyConfigurations = [
            ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: port))
        ]
        let session = URLSession(configuration: configuration)
        return lock.withLock {
            if let relaySession { return relaySession }
            relaySession = session
            return session
        }
    }

    private func start() async -> NWEndpoint.Port? {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        guard let listener = try? NWListener(using: parameters, on: .any) else { return nil }
        listener.newConnectionHandler = { connection in Self.accept(connection) }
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
        lock.withLock { self.listener = listener }
        relayLog.notice("relay listening on \(port.rawValue)")
        return port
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
