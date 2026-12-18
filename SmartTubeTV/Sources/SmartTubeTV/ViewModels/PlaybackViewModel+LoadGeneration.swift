// MARK: - Which load may change the player
//
// A stream attempt can run long after its load was replaced: a fallback waiting on a slow
// client, the AV1 index fetch, the WebM server start. Each load's tasks work on their own
// `PlaybackSession`, which nobody shows any more once another load came, and end with it. Only what
// changes the player itself checks `isCurrentLoad(_:)`. The other checks for a cancelled task are for
// work replaced inside one load: a reload that another one took over still holds the load on screen.

extension PlaybackViewModel {
    /// Whether the running task may still change the player for `load`: it is not cancelled, and the
    /// load has not ended.
    func isCurrentLoad(_ load: PlaybackSession) -> Bool {
        !Task.isCancelled && !load.hasEnded
    }

    /// Starts keeping the position while a reload's new item loads (`isQualityChangePending`).
    /// Returns the ticket that ends it (`PlaybackSession.endPositionHold`).
    func beginPositionHold() -> Int {
        isQualityChangePending = true
        return session.positionHoldTicket
    }
}
