import Foundation
import Network
import SmartTubeCore

extension WebMRemuxServer {
    func accept(_ connection: NWConnection) {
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
            let resource = await self.resource(request.path)
            guard !Task.isCancelled else {
                connection.cancel()
                return
            }
            Self.respond(on: connection, to: request, with: resource)
        }
        // AVPlayer cancels a request by closing its connection: stop waiting for the segment,
        // which cancels its download when no other request waits for it.
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, isComplete, error in
            if isComplete || error != nil { task.cancel() }
        }
    }

    private static func respond(
        on connection: NWConnection, to request: LoopbackHTTPRequest, with resource: (body: [UInt8], type: String)?
    ) {
        let close = NWConnection.SendCompletion.contentProcessed { _ in connection.cancel() }
        guard let resource else {
            remuxLog.error("404 \(request.path, privacy: .public)")
            connection.send(content: Data(LoopbackHTTPResponse.notFound.utf8), completion: close)
            return
        }
        let range = ByteRange.resolve(request.range, length: resource.body.count)
        let header = LoopbackHTTPResponse.header(for: range, length: resource.body.count, contentType: resource.type)
        let body: Data
        switch range {
        case .full: body = Data(resource.body)
        case .partial(let bytes): body = Data(resource.body[bytes])
        case .unsatisfiable: body = Data()
        }
        // The header and the body go out separately: no copy of the body to join them.
        guard request.method != "HEAD", !body.isEmpty else {
            connection.send(content: Data(header.utf8), completion: close)
            return
        }
        connection.send(content: Data(header.utf8), completion: .idempotent)
        connection.send(content: body, completion: close)
    }
}
