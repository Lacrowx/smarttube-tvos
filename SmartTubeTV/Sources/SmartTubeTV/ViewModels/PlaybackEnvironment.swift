import AVFoundation

/// What the player waits for and asks outside the app: the status of its items, the time, the
/// stream servers and this device's decoders. Tests script them.
struct PlaybackEnvironment: Sendable {
    var itemStatuses: any ItemStatusSource = ObservedItemStatuses()
    var clock = PlaybackClock()
    var http: any MediaHTTP = URLSessionMediaHTTP()
    var decoders = VideoDecoders()
    var tracks: any TrackSource = AssetTracks()

    /// `item`'s status until it is ready, failed, or neither by `timeout`.
    @MainActor
    func statusStream(
        of item: AVPlayerItem, timeout: Duration = PlaybackTuning.itemStatusTimeout
    ) -> AsyncStream<AVPlayerItem.Status> {
        item.statusStream(timeout: timeout, source: itemStatuses, clock: clock)
    }
}

/// The time the player's deadlines and delays go by.
struct PlaybackClock: Sendable {
    var now: @Sendable () -> ContinuousClock.Instant = { .now }
    var sleep: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
}

/// The codecs this device decodes in hardware, apart from H.264.
struct VideoDecoders: Sendable {
    var vp9: @MainActor @Sendable () -> Bool = { HLSPlaybackPolicy.vp9DecoderAvailable }
    var av1: @Sendable () -> Bool = { HLSPlaybackPolicy.av1DecoderAvailable }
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
