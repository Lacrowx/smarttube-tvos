import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - The regular route
//
// The load's own HLS stream (`RegularRoute`). Unlike the others it starts before its item is
// ready: the second loading phase runs beside the fast start. A failure reloads through
// `reloadInPlace`.

extension PlaybackViewModel {
    /// Whether `item` still has the fast start's cap: it was never seen ready.
    func awaitsQualityRamp(_ item: AVPlayerItem) -> Bool {
        item.preferredMaximumResolution == RegularRoute.fastStartResolution
    }

    /// Plays `playlist`, the HLS stream of the load's answer `info`.
    func startRegularStream(for load: PlaybackSession, info: PlayerInfo, playlist: URL) async {
        let stream = await RegularRoute(info: info, playlist: playlist).prepare(for: load, in: routeContext)
        let item = stream.item
        let label = stream.route.description
        install(item, for: load) {
            adopt(stream, in: load)
            cutMenuToOwnStream(of: load)
            load.duration = info.video.duration ?? 0
        } then: { [weak self] in
            self?.regularItem(item, for: load, label: label, became: $0)
        }

        // Commands are removed in suspend()/stop().
        setupRemoteCommandCenter()
        // Re-activate the audio session. stop() calls setActive(false) to release
        // the session to other apps; without this call on the next load() the player
        // starts silently because AVFoundation cannot acquire the inactive session.
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            playerLog.notice("[loadAsync] AVAudioSession activated before playback")
        } catch {
            playerLog.error("[loadAsync] AVAudioSession setActive(true) failed: \(error.localizedDescription)")
        }
        // Audio-only swap, stall watch, rate and Phase 2: the same for every route.
        await didStartPlayback(item, for: load, info: info, route: stream.route)
    }

    /// Ends the load once the regular stream's `item` is ready and then lifts its fast-start quality
    /// cap; reloads the video when the item doesn't play.
    func regularItem(_ item: AVPlayerItem, for load: PlaybackSession, label: String, became outcome: InstallOutcome) {
        switch outcome {
        case .ready:
            loadedItemBecameReady(item, for: load, label: label)
            if awaitsQualityRamp(item) { rampQuality(of: item, for: load) }
        case .failed, .timedOut:
            logFailure(outcome, label: label, in: load)
            reloadAfterPrimaryFailure(of: load, error: outcome.error)
        case .superseded:
            break
        }
    }

    /// Lifts the fast start's cap to the preferred quality shortly after the first frame: new hints
    /// for the same item.
    private func rampQuality(of item: AVPlayerItem, for load: PlaybackSession) {
        let height = settings.preferredQuality.maxHeight
        Task { [weak item, clock = environment.clock] in
            await clock.sleep(PlaybackTuning.fastStartRampDelay)
            load.startLatency.toHighQualityMs = load.startLatency.elapsedMs
            // The system's own buffer again, so scrubbing has enough lookahead.
            item?.preferredForwardBufferDuration = 0
            item?.capQuality(at: height)
            playerLog.notice(
                "[fast-start] ABR ramp → \(height.map { "\($0)p" } ?? "Auto (unconstrained)") + buffer unconstrained")
        }
    }

    /// The regular path's item failed or never became ready: reload the video with fresh
    /// URLs where it stopped.
    func reloadAfterPrimaryFailure(of load: PlaybackSession, error: Error?) {
        load.run(.retry) { await self.reloadInPlace(for: load, originalError: error) }
    }
}
