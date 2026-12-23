import AVFoundation

/// What the player waits for and asks outside the app: the status of its items, the time, the
/// stream servers, this device's decoders and the TV's mode. Tests script them.
struct PlaybackEnvironment: Sendable {
    var itemStatuses: any ItemStatusSource = ObservedItemStatuses()
    var clock = PlaybackClock()
    var http: any MediaHTTP = URLSessionMediaHTTP()
    var decoders = VideoDecoders()
    var tracks: any TrackSource = AssetTracks()
    var audioOutput = AudioOutput()
    var displaySwitch = DisplaySwitch()
    var playerScript: @Sendable () async throws -> YouTubePlayerScript = {
        try await NChallengeSolver.shared.currentPlayer(.main)
    }
}

/// The time the player's deadlines and delays go by.
struct PlaybackClock: Sendable {
    var now: @Sendable () -> ContinuousClock.Instant = { .now }
    var sleep: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    /// What `operation` returns. After `limit` it is cancelled, and this throws `URLError.timedOut`.
    func within<Value: Sendable>(
        _ limit: Duration, _ operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try await withThrowingTaskGroup(of: Value.self) { group in
            defer { group.cancelAll() }
            group.addTask(operation: operation)
            group.addTask {
                await sleep(limit)
                try Task.checkCancellation()
                throw URLError(.timedOut)
            }
            guard let value = try await group.next() else { throw CancellationError() }
            return value
        }
    }

    /// `task`'s value, or nil once `limit` has passed or the caller is cancelled. The task goes on.
    func value<Value: Sendable>(of task: Task<Value, Never>, within limit: Duration) async -> Value? {
        let (values, continuation) = AsyncStream.makeStream(of: Value.self)
        let value = Task {
            continuation.yield(await task.value)
            continuation.finish()
        }
        let deadline = Task {
            await sleep(limit)
            continuation.finish()
        }
        defer {
            value.cancel()
            deadline.cancel()
        }
        for await value in values { return value }
        return nil
    }
}

/// The codecs this device decodes in hardware, apart from H.264.
struct VideoDecoders: Sendable {
    var vp9: @MainActor @Sendable () -> Bool = { HLSPlaybackPolicy.vp9DecoderAvailable }
    var av1: @Sendable () -> Bool = { HLSPlaybackPolicy.av1DecoderAvailable }
}

/// Where the Apple TV's sound goes.
struct AudioOutput: Sendable {
    /// How many channels the output plays: more than two for a receiver or soundbar with surround
    /// sound, or headphones with Spatial Audio, which renders surround sound in them.
    var channels: @MainActor @Sendable () -> Int = {
        let session = AVAudioSession.sharedInstance()
        let spatial = session.currentRoute.outputs.contains(where: \.isSpatialAudioEnabled)
        return max(session.maximumOutputNumberOfChannels, spatial ? 8 : 2)
    }
}

/// Where a player item's status comes from.
protocol ItemStatusSource: Sendable {
    func status(of item: AVPlayerItem) -> AVPlayerItem.Status
    /// Reports `item`'s status now and at every change, until the returned closure is called.
    func observe(
        _ item: AVPlayerItem, report: @escaping @Sendable (AVPlayerItem.Status) -> Void
    ) -> @Sendable () -> Void
}

/// The item's own status.
struct ObservedItemStatuses: ItemStatusSource {
    func status(of item: AVPlayerItem) -> AVPlayerItem.Status { item.status }

    func observe(
        _ item: AVPlayerItem, report: @escaping @Sendable (AVPlayerItem.Status) -> Void
    ) -> @Sendable () -> Void {
        let observer = item.observe(\.status, options: [.initial, .new]) { item, _ in report(item.status) }
        return { observer.invalidate() }
    }
}
