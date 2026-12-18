import AVFoundation

// MARK: - Track loading with a timeout

/// The video tracks of one asset and the audio tracks of another, loaded together.
/// AVAssetTrack is not Sendable; the pair is handed over once, through the race stream,
/// and not touched concurrently afterwards.
struct LoadedTracks: @unchecked Sendable {
    let video: [AVAssetTrack]
    let audio: [AVAssetTrack]
    /// Kept because a track doesn't keep its asset alive, and can't be composed without it.
    let videoAsset: AVURLAsset
    let audioAsset: AVURLAsset
}

/// Where a composition's tracks come from.
protocol TrackSource: Sendable {
    func load(
        video: AVURLAsset, audio: AVURLAsset, timeout: Duration, clock: PlaybackClock
    ) async -> LoadedTracks?
}

struct AssetTracks: TrackSource {
    func load(
        video: AVURLAsset, audio: AVURLAsset, timeout: Duration, clock: PlaybackClock
    ) async -> LoadedTracks? {
        await LoadedTracks.load(video: video, audio: audio, timeout: timeout, clock: clock)
    }
}

extension LoadedTracks {
    /// Loads `videoAsset`'s video tracks and `audioAsset`'s audio tracks, or returns `nil`
    /// when either load fails or `timeout` passes first. The load and the timer run in
    /// detached tasks so main-actor pressure cannot hold them up, and a CDN that holds the
    /// connection open cannot stall the caller beyond `timeout`.
    static func load(
        video videoAsset: AVURLAsset, audio audioAsset: AVURLAsset, timeout: Duration,
        clock: PlaybackClock = PlaybackClock()
    ) async
        -> LoadedTracks?
    {
        let (stream, continuation) = AsyncStream<LoadedTracks?>.makeStream()
        Task.detached {
            let tracks: LoadedTracks? = try? await { () async throws -> LoadedTracks in
                async let video = videoAsset.loadTracks(withMediaType: .video)
                async let audio = audioAsset.loadTracks(withMediaType: .audio)
                let (loadedVideo, loadedAudio) = try await (video, audio)
                return LoadedTracks(
                    video: loadedVideo, audio: loadedAudio, videoAsset: videoAsset, audioAsset: audioAsset)
            }()
            continuation.yield(tracks)
            continuation.finish()
        }
        // After either task finishes the stream, the other's yield and finish do nothing.
        Task.detached {
            await clock.sleep(timeout)
            continuation.yield(nil)
            continuation.finish()
        }
        return await stream.first(where: { @Sendable _ in true }) ?? nil
    }
}
