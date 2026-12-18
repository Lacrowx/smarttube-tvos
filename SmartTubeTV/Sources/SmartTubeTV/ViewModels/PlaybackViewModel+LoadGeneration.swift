// MARK: - Which load may change the player
//
// A stream attempt can run long after its load was replaced: a fallback waiting on a slow
// client, the AV1 index fetch, the WebM server start. Each load's tasks work on their own
// `PlaybackSession`; before one changes what loads share (the player, what the screen shows) it
// checks `isCurrentLoad(_:)`, so an old attempt can't leave its stream or formats on the next video.

extension PlaybackViewModel {
    /// Whether the running task may still change the player for `load`: it is not cancelled, and no
    /// `load()` or `close()` came since.
    func isCurrentLoad(_ load: PlaybackSession) -> Bool {
        !Task.isCancelled && load === session && !isClosed
    }

    /// Starts keeping the position while a reload's new item loads (`isQualityChangePending`).
    /// Returns the ticket that ends it (`endPositionHold`).
    func beginPositionHold() -> Int {
        isQualityChangePending = true
        return positionHoldTicket
    }

    /// Ends the hold `ticket` began, unless a later reload or quality change has set the flag
    /// since: a cancelled reload must not end its successor's hold.
    func endPositionHold(_ ticket: Int) {
        if positionHoldTicket == ticket { isQualityChangePending = false }
    }
}
