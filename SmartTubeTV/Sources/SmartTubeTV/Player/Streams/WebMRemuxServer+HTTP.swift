import Foundation
import Network
import SmartTubeCore

extension WebMRemuxServer {
    /// A segment request waits for its download. Its task is cancelled when AVPlayer closes the
    /// connection, which cancels the download when no other request waits for it.
    func respond(to request: LoopbackHTTPRequest, on connection: NWConnection) async {
        let resource = await resource(request.path)
        guard !Task.isCancelled else { return }
        Self.respond(on: connection, to: request, with: resource)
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
