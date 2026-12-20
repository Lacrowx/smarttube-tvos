import Foundation
import Network
import SmartTubeCore

/// What the app answers a phone's browser.
struct PhoneHTTPResponse: Equatable {
    var status = "200 OK"
    var contentType = "application/json"
    var headers: [String: String] = [:]
    var body = Data()

    static let badRequest = PhoneHTTPResponse(status: "400 Bad Request")
    /// Not the key of the QR code.
    static let unauthorized = PhoneHTTPResponse(status: "401 Unauthorized")
    static let notFound = PhoneHTTPResponse(status: "404 Not Found")
    /// The Settings PIN is needed first.
    static let locked = PhoneHTTPResponse(status: "423 Locked")
    static let youTubeFailed = PhoneHTTPResponse(status: "502 Bad Gateway")

    static func json(_ value: some Encodable) -> PhoneHTTPResponse {
        guard let body = try? JSONEncoder().encode(value) else { return .notFound }
        return PhoneHTTPResponse(body: body)
    }

    var data: Data {
        let fields = [
            "Content-Type": contentType, "Content-Length": String(body.count), "Cache-Control": "no-store",
            "X-Content-Type-Options": "nosniff", "Connection": "close",
        ].merging(headers) { $1 }
        let header = fields.map { "\($0): \($1)\r\n" }.sorted().joined()
        return Data("HTTP/1.1 \(status)\r\n\(header)\r\n".utf8) + body
    }
}

extension PhonePage {
    /// A phone that left the Wi-Fi never finishes its request, or never takes the answer.
    private static let transferTimeout: Duration = .seconds(15)
    /// Every connection takes one of the app's file descriptors, which the player needs too.
    private static let connectionLimit = 16

    func accept(_ connection: NWConnection) {
        guard openConnections < Self.connectionLimit, case .hostPort(.ipv4(let address), _) = connection.endpoint,
            LocalNetworkAddress.isPrivateIPv4("\(address)".split(separator: "%").first.map(String.init) ?? "")
        else { return connection.cancel() }
        openConnections += 1
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed: connection?.cancel()
                case .cancelled: self?.openConnections -= 1
                default: break
                }
            }
        }
        connection.start(queue: .main)
        receiveRequest(on: connection, received: Data(), timeout: Self.timeout(of: connection))
    }

    private static func timeout(of connection: NWConnection) -> Task<Void, any Error> {
        Task {
            try await Task.sleep(for: transferTimeout)
            connection.cancel()
        }
    }

    /// Reads until the request is complete (it may arrive in more than one piece).
    private func receiveRequest(on connection: NWConnection, received: Data, timeout: Task<Void, any Error>) {
        let pieceLimit = PhoneHTTPRequest.maximumBodyBytes
        connection.receive(minimumIncompleteLength: 1, maximumLength: pieceLimit) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self else { return connection.cancel() }
                let bytes = received + (data ?? Data())
                switch PhoneHTTPRequest.parse(bytes) {
                case .request(let request):
                    timeout.cancel()
                    self.answer(request, on: connection)
                case .incomplete where !done && error == nil:
                    self.receiveRequest(on: connection, received: bytes, timeout: timeout)
                default:
                    timeout.cancel()
                    connection.cancel()
                }
            }
        }
    }

    private func answer(_ request: PhoneHTTPRequest, on connection: NWConnection) {
        Task {
            let response = await answers?.response(to: request) ?? .notFound
            let timeout = Self.timeout(of: connection)
            connection.send(
                content: response.data, isComplete: true,
                completion: .contentProcessed { _ in
                    timeout.cancel()
                    connection.cancel()
                })
        }
    }
}
