import AVFoundation

/// Owns the `AVPlayer`.
@MainActor
final class PlayerStage {
    let player = AVPlayer()

    /// Puts `item` in the player. Every route, quality switch and way back to an earlier item goes
    /// through here.
    /// - Parameter startupBuffer: the seconds of video that are enough to start with. The system
    ///   decides again `PlaybackTuning.startupBufferResetDelay` later.
    func install(_ item: AVPlayerItem, startupBuffer: TimeInterval? = nil, clock: PlaybackClock) {
        // Keeps the pitch at other speeds with the fewest artefacts.
        item.audioTimePitchAlgorithm = .spectral
        if let startupBuffer {
            item.preferredForwardBufferDuration = startupBuffer
            Task { [weak item] in
                await clock.sleep(PlaybackTuning.startupBufferResetDelay)
                item?.preferredForwardBufferDuration = 0
            }
        }
        player.replaceCurrentItem(with: item)
    }

    func removeItem() { player.replaceCurrentItem(with: nil) }
}

/// What became of an item put in the player.
enum InstallOutcome {
    case ready
    case failed((any Error)?)
    /// Neither ready nor failed: AVPlayer waited for the stream in vain, or the deadline passed.
    case timedOut
    /// Its load or switch ended first, so there is nothing left to do for it.
    case superseded

    /// Why the item doesn't play; nil when it does, or when nobody waits for it any more.
    var failure: String? {
        switch self {
        case .failed(let error):
            let url = ((error as? NSError)?.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.logDescription
            return "item failed: \(error?.logDescription ?? "no error")" + (url.map { " at \($0)" } ?? "")
        case .timedOut: return "item never became ready"
        case .ready, .superseded: return nil
        }
    }

    @MainActor var error: (any Error)? {
        switch self {
        case .failed(let error): error
        case .timedOut: AVPlayerItem.statusTimeoutError
        case .ready, .superseded: nil
        }
    }
}

extension PlaybackEnvironment {
    /// Waits until `item` is ready or failed, or `timeout` has passed.
    /// - Parameters:
    ///   - silence: yields when AVPlayer waits for the stream in vain (`StreamHelper.silence`).
    ///   - isCurrent: whether what waits for the item still goes on.
    @MainActor
    func outcome(
        of item: AVPlayerItem, timeout: Duration = PlaybackTuning.itemStatusTimeout,
        silence: AsyncStream<Void>? = nil, while isCurrent: () -> Bool
    ) async -> InstallOutcome {
        for await _ in item.statusStream(timeout: timeout, silence: silence, source: itemStatuses, clock: clock) {}
        guard isCurrent() else { return .superseded }
        switch itemStatuses.status(of: item) {
        case .readyToPlay: return .ready
        case .failed: return .failed(item.error)
        default: return .timedOut
        }
    }
}
