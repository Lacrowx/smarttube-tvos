import Foundation
import SmartTubeCore

/// Which connections a media request goes over.
enum MediaConnections: Sendable {
    /// The app's shared ones.
    case shared
    /// The checks whether a new address is served yet: apart from the others, without cookies or a
    /// cache on disk.
    case readiness
    /// The probes of a file's first bytes, kept apart in the same way.
    case probe
    /// A new one, closed after the request: a speed test must not reuse one that got stuck slow.
    case fresh
    /// For what was issued to this network's IPv4 address (`InnerTubeAPI.playsOnlyOverIPv4`).
    case ipv4
    /// `fresh` for what `ipv4` is for.
    case freshIPv4
}

/// The requests the player itself sends to the stream servers: playlists, file indexes, range
/// probes, the speed test, and the segments it passes on to AVPlayer. What AVPlayer loads itself doesn't pass here.
protocol MediaHTTP: Sendable {
    func data(for request: URLRequest, over connections: MediaConnections) async throws -> (Data, URLResponse)
    /// The response with its body while it arrives: over IPv4, or as the system chooses. A request with a body
    /// goes over TCP.
    func stream(_ request: URLRequest, overIPv4: Bool) async throws -> StreamedResponse
    /// Has the next segment of a SABR stream come over a new connection.
    func renewSABRConnection(overIPv4: Bool)
}

struct URLSessionMediaHTTP: MediaHTTP {
    /// One session for each use: a session per request is never freed.
    private static let readiness = URLSession(configuration: .ephemeral)
    private static let probe = URLSession(configuration: .ephemeral)

    func data(for request: URLRequest, over connections: MediaConnections) async throws -> (Data, URLResponse) {
        switch connections {
        case .shared: return try await URLSession.shared.data(for: request)
        case .readiness: return try await Self.readiness.data(for: request)
        case .probe: return try await Self.probe.data(for: request)
        case .fresh:
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            return try await session.data(for: request)
        case .ipv4:
            let response = try await stream(request, overIPv4: true)
            return (try await response.body.reduce(into: Data()) { $0.append($1) }, response.head)
        case .freshIPv4:
            let relay = ConnectRelay(ipv4Only: true)
            defer { relay.reset() }
            guard let session = await relay.session(configuration: .ephemeral) else {
                throw URLError(.cannotConnectToHost)
            }
            return try await session.data(for: request)
        }
    }

    func stream(_ request: URLRequest, overIPv4: Bool) async throws -> StreamedResponse {
        guard let relay = Self.relay(for: request, overIPv4: overIPv4) else {
            return try await URLSession.shared.streamedResponse(for: request)
        }
        do {
            return try await Self.response(to: request, through: relay)
        } catch let error where !Task.isCancelled && (error as? URLError)?.code != .timedOut {
            // The relay may have lost its listener while the app was suspended.
            relay.reset()
            return try await Self.response(to: request, through: relay)
        }
    }

    func renewSABRConnection(overIPv4: Bool) { (overIPv4 ? ConnectRelay.ipv4Streams : .streams).reset() }

    /// What `request` has to go through, nil when the system's own connections do. A SABR stream sends a few
    /// kilobytes for each segment: over HTTP/3 that ends in packets too large for some lines (DSL), and the
    /// connection hangs.
    static func relay(for request: URLRequest, overIPv4: Bool) -> ConnectRelay? {
        if overIPv4 { return .ipv4Streams }
        return request.httpBody == nil ? nil : .streams
    }

    private static func response(
        to request: URLRequest, through relay: ConnectRelay
    ) async throws -> StreamedResponse {
        guard let session = await relay.session(configuration: .ephemeral) else {
            throw URLError(.cannotConnectToHost)
        }
        return try await session.streamedResponse(for: request)
    }
}
