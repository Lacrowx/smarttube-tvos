import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Putting an item in the player
//
// A route builds its item and hands it over here; what it does about the outcome is its own.

extension PlaybackViewModel {
    /// Puts `item` in the player for `video`'s current load and waits for what becomes of it.
    func install(_ item: AVPlayerItem, for video: Video, startupBuffer: TimeInterval? = nil) async -> InstallOutcome {
        guard isCurrentLoad(video) else { return .superseded }
        stage.install(item, startupBuffer: startupBuffer, clock: environment.clock)
        itemObserverTask?.cancel()
        return await environment.outcome(of: item) { isCurrentLoad(video) }
    }

    /// Puts `item` in the player and lets the load go on; `handle` gets the outcome, unless another
    /// item, video or load has taken over.
    func install(
        _ item: AVPlayerItem, for video: Video, then handle: @escaping @MainActor (InstallOutcome) async -> Void
    ) {
        stage.install(item, clock: environment.clock)
        awaitOutcome(of: item, for: video, then: handle)
    }

    /// `install(_:for:then:)` for an item that is in the player already.
    func awaitOutcome(
        of item: AVPlayerItem, for video: Video, then handle: @escaping @MainActor (InstallOutcome) async -> Void
    ) {
        itemObserverTask?.cancel()
        // Not `self`: an item that stays silent must not keep a closed player alive.
        itemObserverTask = loadBoundTask { [weak self, environment] in
            let outcome = await environment.outcome(of: item) {
                self?.isCurrentLoad(video) == true && self?.player.currentItem === item
            }
            await handle(outcome)
        }
    }

    /// Puts `item`, which has played before, back in the player and goes on at `position`.
    func putBack(_ item: AVPlayerItem, at position: TimeInterval, playing: Bool) {
        stage.install(item, clock: environment.clock)
        if position.isFinite, position > 0.5 { seek(to: position) }
        if playing { player.rate = Float(effectivePlaybackSpeed) }
    }

    /// A load's `item` is ready: shows it at the load's position and notes how long it took.
    func loadedItemBecameReady(_ item: AVPlayerItem, video: Video, label: String) {
        let elapsedMs = Int(Date().timeIntervalSince(session.videoLoadStartedAt) * 1000)
        session.timeToPlayMs = elapsedMs
        logStep("✅ [\(label)] ready after \(elapsedMs) ms")
        playerLog.notice("[benchmark] readyToPlay — \(label) — videoId=\(video.id) title=\(video.title)")
        if elapsedMs > 4_000 {
            AppLogger.logSlowVideoLoad(
                videoId: video.id, elapsedMs: elapsedMs, streamType: label, hasError: item.error != nil,
                errorDescription: item.error?.localizedDescription)
        }
        itemBecameReady(item)
    }

    /// Notes in the timeline why a stream didn't play.
    func logFailure(_ outcome: InstallOutcome, label: String) {
        guard let failure = outcome.failure else { return }
        logStep("❌ [\(label)] \(failure)", failed: true)
    }
}
