import Foundation

/// Which connections a media request goes over.
enum MediaConnections: Sendable {
    /// The app's shared ones.
    case shared
    /// Kept apart from the shared ones, without cookies or a cache on disk.
    case ephemeral
    /// A new one, closed after the request: a speed test must not reuse one that got stuck slow.
    case fresh
}

/// The requests the player itself sends to the stream servers: playlists, file indexes, range
/// probes, the speed test. What AVPlayer loads doesn't pass here.
protocol MediaHTTP: Sendable {
    func data(for request: URLRequest, over connections: MediaConnections) async throws -> (Data, URLResponse)
}

struct URLSessionMediaHTTP: MediaHTTP {
    /// One session for all: a session per request is never freed.
    private static let ephemeral = URLSession(configuration: .ephemeral)

    func data(for request: URLRequest, over connections: MediaConnections) async throws -> (Data, URLResponse) {
        switch connections {
        case .shared: return try await URLSession.shared.data(for: request)
        case .ephemeral: return try await Self.ephemeral.data(for: request)
        case .fresh:
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            return try await session.data(for: request)
        }
    }
}
