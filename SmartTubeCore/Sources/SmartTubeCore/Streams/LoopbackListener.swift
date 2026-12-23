import Foundation
import Network

// What the servers on this device share: listening, and reading a request's header.

extension NWListener {
    /// A listener only this device reaches; nil when there can't be one.
    public static func loopback(on port: NWEndpoint.Port = .any) -> NWListener? {
        let parameters = NWParameters.tcp
        // Listening on every address could get a port that another program has on this one, and that one answers.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        // A port whose last connections are still closing can be had again.
        parameters.allowLocalEndpointReuse = true
        return try? NWListener(using: parameters)
    }

    /// Starts listening. The task has the port once connections are accepted, nil when that fails. A listener that is
    /// cancelled before it started never reports a state, so whoever may cancel it has to wait for this call.
    /// - Parameter changed: gets every state, also the later ones.
    public func startListening(
        _ changed: @escaping @Sendable (State) -> Void
    ) -> Task<NWEndpoint.Port?, Never> {
        let (states, reported) = AsyncStream.makeStream(of: State.self)
        stateUpdateHandler = {
            changed($0)
            reported.yield($0)
        }
        // NWListener requires a dispatch queue.
        start(queue: .global(qos: .userInitiated))
        return Task {
            for await state in states {
                switch state {
                case .ready: return port
                case .waiting, .failed, .cancelled: return nil
                default: break
                }
            }
            return nil
        }
    }
}

extension NWConnection {
    /// Reads until `parse` has a result (a header may arrive in more than one piece); nil when the connection ends
    /// before that.
    public func receiveHeader<Header>(_ parse: ([UInt8]) -> Header?) async -> Header? {
        var bytes: [UInt8] = []
        while true {
            let (piece, isOver) = await receivePiece()
            bytes += piece
            if let header = parse(bytes) { return header }
            if isOver { return nil }
        }
    }

    private func receivePiece() async -> (bytes: [UInt8], isOver: Bool) {
        let limit = LoopbackHTTPRequest.maximumHeaderBytes
        return await withCheckedContinuation { received in
            receive(minimumIncompleteLength: 1, maximumLength: limit) { data, _, done, error in
                received.resume(returning: (data.map { [UInt8]($0) } ?? [], done || error != nil))
            }
        }
    }
}
