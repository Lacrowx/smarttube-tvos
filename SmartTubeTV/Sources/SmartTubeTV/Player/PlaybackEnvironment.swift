import AVFoundation
import SmartTubeCore

/// What the player waits for and asks outside the app: the status of its items, the time, the
/// stream servers, this device's decoders and the TV's mode. Tests script them.
struct PlaybackEnvironment: Sendable {
    var itemStatuses: any ItemStatusSource = ObservedItemStatuses()
    var clock = PlaybackClock()
    var http: any MediaHTTP = URLSessionMediaHTTP()
    var decoders = VideoDecoders()
    var tracks: any TrackSource = AssetTracks()
    var audioOutput = AudioOutput()
    var allowsHDR: @MainActor @Sendable () -> Bool = { TVCapabilities.shared.allowsHDR }
    var displayHeight: @MainActor @Sendable () -> Int = { TVCapabilities.shared.displayHeight }
    var displaySwitch = DisplaySwitch()
    var playerScript: @Sendable () async throws -> YouTubePlayerScript = {
        try await NChallengeSolver.shared.currentPlayer(.main)
    }
}

// MARK: - What suits this Apple TV, its TV and the settings
//
// Every choice of a stream asks here, whatever route or client it is for.

extension PlaybackEnvironment {
    /// The codecs to try for `setting`, skipping ones this device can't decode. Empty when only the regular H.264
    /// path applies.
    @MainActor
    func playbackOrder(for setting: AppSettings.TVVideoCodec) -> [AppSettings.TVVideoCodec] {
        setting.playbackOrder(vp9Supported: decoders.vp9(), av1Supported: decoders.av1())
    }

    /// The most lines worth loading: those of `quality`, for Auto those of the display; nil when any will do.
    @MainActor
    func maximumHeight(for quality: AppSettings.VideoQuality) -> Int? {
        let display = displayHeight()
        return quality.maxHeight ?? (display < 2160 ? display : nil)
    }

    /// Whether `PlayerClient.first` lacks some videos' 4K for this device: it has SDR in AV1 only, and HDR videos in
    /// nothing but HDR.
    @MainActor
    func needsSecondClient(for settings: AppSettings) -> Bool {
        let codecs = playbackOrder(for: settings.tvVideoCodec)
        guard !codecs.isEmpty, maximumHeight(for: settings.preferredQuality) ?? 2160 > 1080 else { return false }
        return !codecs.contains(.av1) || !allowsHDR()
    }
}

/// The time the player's deadlines and delays go by.
struct PlaybackClock: Sendable {
    var now: @Sendable () -> ContinuousClock.Instant = { .now }
    var sleep: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }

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
    /// How many channels the output plays.
    var channels: @MainActor @Sendable () -> Int = { TVCapabilities.shared.audioChannels }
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
