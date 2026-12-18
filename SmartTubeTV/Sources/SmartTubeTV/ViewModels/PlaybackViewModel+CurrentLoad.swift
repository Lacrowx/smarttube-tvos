import SmartTubeCore

// MARK: - What belongs to the current load
//
// The player's views, and what the user does in them, read and change the load the player is on
// (`session`). A load's own work goes through the `PlaybackSession` it was started for.

extension PlaybackViewModel {
    /// The current load's video; nil before the first load.
    var currentVideo: Video? {
        get { session.video.id.isEmpty ? nil : session.video }
        set { session.video = newValue ?? PlaybackSession().video }
    }

    /// What plays the current video (`PlaybackRoute`); nil until a route's item starts.
    var route: PlaybackRoute? {
        get { session.route }
        set { session.route = newValue }
    }

    /// The route playing the current video after a bot check; nil when the stream came the
    /// normal way.
    var blockedNetworkRoute: BlockedNetworkRoute? { route?.blockedNetworkRoute }

    /// See `PlaybackSession.isQualityChangePending`.
    var isQualityChangePending: Bool {
        get { session.isQualityChangePending }
        set {
            if newValue, !session.isQualityChangePending { session.playsAfterQualityChange = player.rate != 0 }
            session.isQualityChangePending = newValue
        }
    }
}
