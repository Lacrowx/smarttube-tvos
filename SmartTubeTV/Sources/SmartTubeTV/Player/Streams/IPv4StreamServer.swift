import Foundation
import Network
import SmartTubeCore
import os

private let serverLog = Logger(subsystem: appSubsystem, category: "IPv4Stream")

/// Loads a stream's segments or files over IPv4 for AVPlayer, which would take IPv6 and be refused
/// (`InnerTubeAPI.playsOnlyOverIPv4`). They are passed on while they arrive, so AVPlayer still
/// measures the real speed and picks the quality by it.
final class IPv4StreamServer: StreamHelper {
    private static let streamHostSuffix = ".googlevideo.com"

    /// What every request to the stream servers is sent with, whatever AVPlayer asked with.
    let headers: StreamHeaders
    private let server: LoopbackHTTPServer

    init(headers: StreamHeaders, http: any MediaHTTP) {
        self.headers = headers
        server = LoopbackHTTPServer { request, connection in
            await Self.passOn(request, to: connection, headers: headers, http: http)
        }
    }

    /// False when the server can't listen.
    func start() async -> Bool { await server.start() }

    func stop() { server.stop() }

    // MARK: Addresses

    /// `segment`, or a whole file, as this server serves it: `https://host/path` becomes `http://127.0.0.1:port/host/path`.
    /// What isn't on a stream server (subtitles) stays as it is.
    func address(of segment: URL) -> URL {
        URL(string: localized(playlist: segment.absoluteString)) ?? segment
    }

    /// A media playlist with its segments, which all come from one host, loaded from this server.
    func localized(playlist: String) -> String {
        guard let scheme = playlist.range(of: "https://"), let address = server.address else { return playlist }
        let host = playlist[scheme.upperBound...].prefix { $0 != "/" }
        guard host.hasSuffix(Self.streamHostSuffix) else { return playlist }
        return playlist.replacingOccurrences(of: "https://\(host)/", with: "\(address.absoluteString)\(host)/")
    }

    /// The stream server's address a request's path stands for; nil for any other server.
    static func segment(atPath path: String) -> URL? {
        guard let url = URL(string: "https:/" + path), url.host()?.hasSuffix(streamHostSuffix) == true else {
            return nil
        }
        return url
    }

    // MARK: Serving

    private static func passOn(
        _ request: LoopbackHTTPRequest, to connection: NWConnection, headers: StreamHeaders, http: any MediaHTTP
    ) async {
        defer { connection.finish() }
        guard let url = segment(atPath: request.path) else {
            try? await connection.send(Data(LoopbackHTTPResponse.notFound.utf8))
            return
        }
        var upstream = URLRequest(url: url, timeoutInterval: 15)
        upstream.setHeaders(headers)
        upstream.setValue(request.range, forHTTPHeaderField: "Range")
        // The length passed on is the one of the bytes as sent.
        upstream.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        var headerIsOut = false
        do {
            let response = try await http.streamOverIPv4(upstream)
            headerIsOut = true
            if response.head.statusCode >= 400 {
                serverLog.error("HTTP \(response.head.statusCode) for \(url.logDescription, privacy: .public)")
            }
            try await connection.send(Data(LoopbackHTTPResponse.header(passingOn: response.head).utf8))
            for try await piece in response.body { try await connection.send(piece) }
        } catch {
            guard !Task.isCancelled else { return }
            serverLog.error(
                "\(url.logDescription, privacy: .public): \(error.localizedDescription, privacy: .public)")
            // Otherwise the body ends sooner than announced, which AVPlayer notices.
            guard !headerIsOut else { return }
            try? await connection.send(Data(LoopbackHTTPResponse.badGateway.utf8))
        }
    }
}

extension NWConnection {
    fileprivate func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (sent: CheckedContinuation<Void, any Error>) in
            send(
                content: data,
                completion: .contentProcessed { error in
                    if let error { sent.resume(throwing: error) } else { sent.resume() }
                })
        }
    }

    /// Closes the connection once everything sent is out.
    fileprivate func finish() {
        send(content: nil, isComplete: true, completion: .contentProcessed { _ in self.cancel() })
    }
}
