import AVFoundation
import SmartTubeCore
import os

private let statusLog = Logger(subsystem: appSubsystem, category: "Player")

extension AVPlayerItem {
    var statusStream: AsyncStream<AVPlayerItem.Status> {
        AsyncStream { continuation in
            let observer = observe(\.status, options: [.initial, .new]) { item, _ in
                continuation.yield(item.status)
                if item.status == .readyToPlay || item.status == .failed {
                    continuation.finish()
                }
            }
            continuation.onTermination = { _ in observer.invalidate() }
        }
    }

    /// The error a route reports for an item that stayed neither ready nor failed past its
    /// deadline (`statusStream(timeout:)`).
    static var statusTimeoutError: NSError {
        NSError(
            domain: NSURLErrorDomain, code: NSURLErrorTimedOut,
            userInfo: [NSLocalizedDescriptionKey: "The player item was not ready in time."])
    }

    /// `statusStream` that also finishes after `timeout` when the item is by then neither ready
    /// nor failed, so a route waiting on it gives up instead of waiting forever. `silence` finishes it sooner.
    func statusStream(
        timeout: Duration, silence: AsyncStream<Void>? = nil, source: any ItemStatusSource = ObservedItemStatuses(),
        clock: PlaybackClock = PlaybackClock()
    ) -> AsyncStream<AVPlayerItem.Status> {
        let (stream, continuation) = AsyncStream.makeStream(of: AVPlayerItem.Status.self)
        let stopObserving = source.observe(self) { status in
            continuation.yield(status)
            if status == .readyToPlay || status == .failed {
                continuation.finish()
            }
        }
        let timer = Task {
            await clock.sleep(timeout)
            guard !Task.isCancelled else { return }
            statusLog.error("item neither ready nor failed after \(timeout, privacy: .public): giving up")
            continuation.finish()
        }
        let silent = silence.map { silence in
            Task {
                for await _ in silence {
                    statusLog.error("AVPlayer waited for the stream in vain: giving up")
                    continuation.finish()
                }
            }
        }
        continuation.onTermination = { _ in
            stopObserving()
            timer.cancel()
            silent?.cancel()
        }
        return stream
    }

    /// An `AsyncStream` that emits the first finite, positive `duration` value observed
    /// via KVO on `AVPlayerItem.duration`, then finishes. For some HLS streams the
    /// duration is `.invalid` at `.readyToPlay` and only becomes valid after the first
    /// playlist segments are loaded — this stream handles that deferred case.
    var firstValidDurationStream: AsyncStream<TimeInterval> {
        AsyncStream { continuation in
            let observer = observe(\.duration, options: [.initial, .new]) { item, _ in
                let seconds = item.duration.seconds
                if seconds.isFinite && seconds > 0 {
                    continuation.yield(seconds)
                    continuation.finish()
                }
            }
            continuation.onTermination = { _ in observer.invalidate() }
        }
    }
}
