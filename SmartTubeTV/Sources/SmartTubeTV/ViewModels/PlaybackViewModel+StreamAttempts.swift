import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Stream attempts
//
// Plays an item a route prepared itself. The cascade that orders them is in
// `PlaybackViewModel+Fallback.swift`.

extension PlaybackViewModel {

    /// Plays `item` for the load: true once it plays and the load's second phase has begun.
    func playPreparedItem(
        _ item: AVPlayerItem, for load: PlaybackSession, info: PlayerInfo, route: PlaybackRoute
    ) async -> Bool {
        let label = route.description
        let outcome = await install(item, for: load, startupBuffer: 0.5)
        switch outcome {
        case .ready:
            loadedItemBecameReady(item, for: load, label: label)
            guard await didStartPlayback(item, for: load, info: info, route: route) else { return false }
            startQualityPrefetch(for: load, info: info)
            return true
        case .failed, .timedOut:
            logFailure(outcome, label: label, in: load)
            return false
        case .superseded:
            return false
        }
    }
}
