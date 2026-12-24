import Foundation
import os

/// A track of `TrackServer`, which can be loaded only once AVPlayer asks for it.
final class LateTrack: Sendable {
    private let load: @Sendable () async -> StreamTrack?
    private let loading = OSAllocatedUnfairLock<Task<StreamTrack?, Never>?>(initialState: nil)

    init(_ load: @escaping @Sendable () async -> StreamTrack?) { self.load = load }

    convenience init(_ track: StreamTrack) { self.init { track } }

    /// Nil when it doesn't load; then the next request tries again.
    func value() async -> StreamTrack? {
        let task = loading.withLock { loading in
            let task = loading ?? Task { [load] in await load() }
            loading = task
            return task
        }
        let track = await task.value
        if track == nil { loading.withLock { if $0 == task { $0 = nil } } }
        return track
    }
}
