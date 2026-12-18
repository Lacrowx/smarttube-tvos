import AVFoundation
import SmartTubeCore

/// One way to play a video from a client's answer. `StreamPlan` decides which ones are tried and in
/// what order; `PlaybackViewModel.play(_:for:)` plays what a route prepares.
@MainActor
protocol StreamRoute {
    /// What plays once the route's item starts; its description labels the route's log lines.
    var route: PlaybackRoute { get }

    /// Builds the route's item. It may read `load` and log to it, but changes nothing there: what a
    /// replaced load prepared is dropped. Throws `StreamUnavailable` when this route can't play the video.
    func prepare(for load: PlaybackSession, in context: RouteContext) async throws -> PreparedStream
}

/// Why a route has nothing to play: expected now and then, unlike other errors.
struct StreamUnavailable: Error, CustomStringConvertible {
    let description: String
    init(_ reason: String) { description = reason }
}

/// What the routes read besides the load.
struct RouteContext {
    let settings: AppSettings
    let environment: PlaybackEnvironment
}

/// An item ready for the player and what belongs to it. The load keeps it while its item is the
/// video's (`PlaybackSession.stream`).
@MainActor
final class PreparedStream {
    let item: AVPlayerItem
    let route: PlaybackRoute
    /// The answer it comes from.
    let info: PlayerInfo
    /// What an error log names as the stream.
    let url: URL?
    /// What the quality menu offers with it.
    let formats: [VideoFormat]

    init(item: AVPlayerItem, route: PlaybackRoute, info: PlayerInfo, url: URL?, formats: [VideoFormat]) {
        self.item = item
        self.route = route
        self.info = info
        self.url = url
        self.formats = formats
    }
}
