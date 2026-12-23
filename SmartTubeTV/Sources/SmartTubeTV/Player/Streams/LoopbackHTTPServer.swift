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
    private var isStopped = false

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
        guard await listen(on: .any) else {
            stop()
            return false
        }
        return true
    }

    /// For good: a stopped server doesn't start again.
    func stop() {
        let listener = lock.withLock {
            defer {
                self.listener = nil
                port = nil
                isStopped = true
            }
            return self.listener
        }
        listener?.cancel()
    }

    private func listen(on port: NWEndpoint.Port) async -> Bool {
        guard let listener = NWListener.loopback(on: port) else { return false }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        // Within the lock, so that `stop` never cancels a listener that hasn't started.
        let listening = lock.withLock { () -> Task<NWEndpoint.Port?, Never>? in
            guard !isStopped else { return nil }
            self.listener = listener
            listenerReady = false
            return listener.startListening { [weak self, weak listener] state in
                serverLog.notice("listener: \(String(describing: state), privacy: .public)")
                guard let self, let listener else { return }
                switch state {
                case .ready: noteReady(listener)
                case .failed: listenAgain(replacing: listener)
                default: break
                }
            }
        }
        return await listening?.value != nil
    }

    private func noteReady(_ listener: NWListener) {
        lock.withLock {
            guard self.listener === listener else { return }
            listenerReady = true
            port = listener.port
        }
    }

    /// The listener failed (a suspended app can lose its sockets): listens again on the same
    /// port, which the playlists and the player's item point to. Only once per listener that got
    /// ready, so a port that can't be had again stops.
    private func listenAgain(replacing failed: NWListener) {
        failed.cancel()
        let (current, port) = lock.withLock { (listener === failed, listenerReady ? self.port : nil) }
        guard current else { return }
        guard let port else { return stop() }
        Task {
            if await listen(on: port) {
                serverLog.notice("listening again on \(port.rawValue)")
            } else {
                serverLog.error("listener failed and can't listen again: stopping")
                stop()
            }
        }
    }

    // MARK: Requests

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .global(qos: .userInitiated))
        Task { [weak self] in
            let header = await connection.receiveHeader { bytes in
                let header = LoopbackHTTPRequest.parse(bytes)
                return header == .incomplete ? nil : header
            }
            guard let self, case .request(let request)? = header else { return connection.cancel() }
            serve(request, on: connection)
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
