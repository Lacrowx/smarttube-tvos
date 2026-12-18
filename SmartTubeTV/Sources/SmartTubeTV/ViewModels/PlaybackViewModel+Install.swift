import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Putting an item in the player
//
// A route builds its item and hands it over here; what it does about the outcome is its own.
//
// A stream attempt can run long after its load was replaced: a fallback waiting on a slow client,
// the AV1 index fetch, the WebM server start. Each load's tasks work on their own `PlaybackSession`,
// which nobody shows any more once another load came, and end with it. So only what changes the player
// itself asks whether its load is still current.

extension PlaybackViewModel {
    /// Puts `item` in the player for `load` and waits for what becomes of it.
    /// - Parameter adopt: changes the load for the new item, right before the player gets it; not run
    ///   for a load that is over.
    func install(
        _ item: AVPlayerItem, for load: PlaybackSession, startupBuffer: TimeInterval? = nil,
        adopt: () -> Void = {}
    ) async -> InstallOutcome {
        guard put(item, in: load, startupBuffer: startupBuffer, adopt: adopt) else { return .superseded }
        load.itemObserverTask?.cancel()
        return await load.outcome(of: item, in: environment)
    }

    /// Puts `item` in the player and lets the load go on; `handle` gets the outcome, unless another
    /// item has taken its place by then.
    func install(
        _ item: AVPlayerItem, for load: PlaybackSession, startupBuffer: TimeInterval? = nil,
        adopt: () -> Void = {}, then handle: @escaping @MainActor (InstallOutcome) async -> Void
    ) {
        guard put(item, in: load, startupBuffer: startupBuffer, adopt: adopt) else { return }
        // Not `self`: an item that stays silent must not keep a closed player alive.
        let observer = load.run { [weak self, environment] in
            let outcome = await load.outcome(of: item, in: environment)
            guard self?.player.currentItem === item else { return }
            await handle(outcome)
        }
        // Last: the observer it replaces may be the task running now.
        load.itemObserverTask?.cancel()
        load.itemObserverTask = observer
    }

    /// Whether the player got `item`.
    private func put(
        _ item: AVPlayerItem, in load: PlaybackSession, startupBuffer: TimeInterval?, adopt: () -> Void
    ) -> Bool {
        guard load.isCurrent else { return false }
        adopt()
        stage.install(item, startupBuffer: startupBuffer, clock: environment.clock)
        return true
    }

    /// Puts `item`, which has played before, back in the player and goes on at `position`.
    func putBack(_ item: AVPlayerItem, at position: TimeInterval, playing: Bool) {
        stage.install(item, clock: environment.clock)
        if position.isFinite, position > 0.5 { seek(to: position) }
        if playing { player.rate = Float(effectivePlaybackSpeed) }
    }

    /// A load's `item` is ready: shows it at the load's position and notes how long it took.
    func loadedItemBecameReady(_ item: AVPlayerItem, for load: PlaybackSession, label: String) {
        let elapsedMs = Int(Date().timeIntervalSince(load.videoLoadStartedAt) * 1000)
        load.timeToPlayMs = elapsedMs
        load.logStep("✅ [\(label)] ready after \(elapsedMs) ms")
        playerLog.notice("[benchmark] readyToPlay — \(label) — videoId=\(load.video.id) title=\(load.video.title)")
        if elapsedMs > 4_000 {
            AppLogger.logSlowVideoLoad(
                videoId: load.video.id, elapsedMs: elapsedMs, streamType: label, hasError: item.error != nil,
                errorDescription: item.error?.localizedDescription)
        }
        itemBecameReady(item, for: load)
    }

    /// Notes in the load's timeline why a stream didn't play.
    func logFailure(_ outcome: InstallOutcome, label: String, in load: PlaybackSession) {
        guard let failure = outcome.failure else { return }
        load.logStep("❌ [\(label)] \(failure)", failed: true)
    }
}
