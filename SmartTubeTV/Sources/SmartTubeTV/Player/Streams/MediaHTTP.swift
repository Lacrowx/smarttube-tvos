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
    /// Over `MediaConnections.shared` or `.ipv4`, with the body while it arrives.
    func stream(_ request: URLRequest, overIPv4: Bool) async throws -> StreamedResponse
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
            let relay = IPv4Relay()
            defer { relay.reset() }
            guard let session = await relay.session(configuration: .ephemeral) else {
                throw URLError(.cannotConnectToHost)
            }
            return try await session.data(for: request)
        }
    }

    func stream(_ request: URLRequest, overIPv4: Bool) async throws -> StreamedResponse {
        guard overIPv4 else { return try await URLSession.shared.streamedResponse(for: request) }
        do {
            return try await Self.relayed(request)
        } catch let error where !Task.isCancelled && (error as? URLError)?.code != .timedOut {
            // The relay may have lost its listener while the app was suspended.
            IPv4Relay.streams.reset()
            return try await Self.relayed(request)
        }
    }

    private static func relayed(_ request: URLRequest) async throws -> StreamedResponse {
        guard let session = await IPv4Relay.streams.session(configuration: .ephemeral) else {
            throw URLError(.cannotConnectToHost)
        }
        return try await session.streamedResponse(for: request)
    }
}
