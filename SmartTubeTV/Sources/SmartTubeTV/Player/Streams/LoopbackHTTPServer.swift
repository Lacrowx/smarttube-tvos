import Foundation
import Network
import SmartTubeCore
import os

private let serverLog = Logger(subsystem: appSubsystem, category: "LoopbackHTTP")

/// The HTTP server on this device that AVPlayer loads from where the app itself has to fetch or make
/// the segments: AVAssetResourceLoader can't supply them. `respond` answers one request and is
/// cancelled when AVPlayer closes the connection.
final class LoopbackHTTPServer: @unchecked Sendable {
    typealias Responder = @Sendable (LoopbackHTTPRequest, NWConnection) async -> Void

    private let respond: Responder
    private let lock = NSLock()
    private var listener: NWListener?
    private var listenerReady = false
    private var port: NWEndpoint.Port?

    init(respond: @escaping Responder) { self.respond = respond }

    /// A load replaced while it prepared its stream never stops its server.
    deinit { listener?.cancel() }

    /// Where the server is reached, with a trailing slash; nil when it isn't running.
    var address: URL? {
        lock.withLock { port }.flatMap { URL(string: "http://127.0.0.1:\($0.rawValue)/") }
    }

    // MARK: Listening

    /// Starts listening; false when it can't.
    func start() async -> Bool {
        guard let listener = listen(on: .any) else { return false }
        for _ in 0..<40 where (listener.port?.rawValue ?? 0) == 0 {
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard let port = listener.port, port.rawValue != 0 else {
            stop()
            return false
        }
        lock.withLock { self.port = port }
        return true
    }

    func stop() {
        let listener = lock.withLock {
            defer {
                self.listener = nil
                port = nil
            }
            return self.listener
        }
        listener?.cancel()
    }

    private func listen(on port: NWEndpoint.Port) -> NWListener? {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters, on: port) else { return nil }
        lock.withLock {
            self.listener = listener
            listenerReady = false
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            serverLog.notice("listener: \(String(describing: state), privacy: .public)")
            guard let self, let listener else { return }
            switch state {
            case .ready: lock.withLock { if self.listener === listener { listenerReady = true } }
            case .failed: listenAgain(replacing: listener)
            default: break
            }
        }
        // NWListener requires a dispatch queue.
        listener.start(queue: .global(qos: .userInitiated))
        return listener
    }

    /// The listener failed (a suspended app can lose its sockets): listens again on the same
    /// port, which the playlists and the player's item point to. Only once per listener that got
    /// ready, so a port that can't be had again stops.
    private func listenAgain(replacing failed: NWListener) {
        failed.cancel()
        let (current, port) = lock.withLock { (listener === failed, listenerReady ? self.port : nil) }
        guard current else { return }
        guard let port, listen(on: port) != nil else {
            serverLog.error("listener failed and can't listen again: stopping")
            stop()
            return
        }
        // Stopped while the new listener started.
        guard lock.withLock({ self.port }) != nil else { return stop() }
        serverLog.notice("listening again on \(port.rawValue)")
    }

    // MARK: Requests

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .global(qos: .userInitiated))
        receiveRequest(on: connection, buffer: [])
    }

    /// Reads until the request header is complete (it may arrive in more than one piece).
    private func receiveRequest(on connection: NWConnection, buffer: [UInt8]) {
        let limit = LoopbackHTTPRequest.maximumHeaderBytes
        connection.receive(minimumIncompleteLength: 1, maximumLength: limit) { [weak self] data, _, done, error in
            guard let self else {
                connection.cancel()
                return
            }
            let bytes = buffer + (data.map { [UInt8]($0) } ?? [])
            switch LoopbackHTTPRequest.parse(bytes) {
            case .request(let request):
                self.serve(request, on: connection)
            case .incomplete where !done && error == nil:
                self.receiveRequest(on: connection, buffer: bytes)
            default:
                connection.cancel()
            }
        }
    }

    private func serve(_ request: LoopbackHTTPRequest, on connection: NWConnection) {
        let task = Task {
            await respond(request, connection)
            if Task.isCancelled { connection.cancel() }
        }
        // AVPlayer cancels a request by closing its connection.
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, isComplete, error in
            if isComplete || error != nil { task.cancel() }
        }
    }
}

extension NWConnection {
    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (sent: CheckedContinuation<Void, any Error>) in
            send(
                content: data,
                completion: .contentProcessed { error in
                    if let error { sent.resume(throwing: error) } else { sent.resume() }
                })
        }
    }

    /// Closes the connection once everything sent is out.
    func finish() {
        send(content: nil, isComplete: true, completion: .contentProcessed { _ in self.cancel() })
    }
}
