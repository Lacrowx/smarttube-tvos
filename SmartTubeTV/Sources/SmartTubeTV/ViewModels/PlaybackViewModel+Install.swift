import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Putting an item in the player
//
// A route builds its item and hands it over here; what it does about the outcome is its own.

extension PlaybackViewModel {
    /// Puts `item` in the player for `load` and waits for what becomes of it.
    func install(
        _ item: AVPlayerItem, for load: PlaybackSession, startupBuffer: TimeInterval? = nil
    ) async -> InstallOutcome {
        guard isCurrentLoad(load) else { return .superseded }
        stage.install(item, startupBuffer: startupBuffer, clock: environment.clock)
        load.itemObserverTask?.cancel()
        return await environment.outcome(of: item) { isCurrentLoad(load) }
    }

    /// Puts `item` in the player and lets the load go on; `handle` gets the outcome, which is
    /// `superseded` too when another item has taken its place.
    func install(
        _ item: AVPlayerItem, for load: PlaybackSession, startupBuffer: TimeInterval? = nil,
        then handle: @escaping @MainActor (InstallOutcome) async -> Void
    ) {
        guard isCurrentLoad(load) else { return }
        stage.install(item, startupBuffer: startupBuffer, clock: environment.clock)
        // Not `self`: an item that stays silent must not keep a closed player alive.
        let observer = load.run { [weak self, environment] in
            let outcome = await environment.outcome(of: item) {
                self?.isCurrentLoad(load) == true && self?.player.currentItem === item
            }
            await handle(outcome)
        }
        // Last: the observer it replaces may be the task running now.
        load.itemObserverTask?.cancel()
        load.itemObserverTask = observer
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
