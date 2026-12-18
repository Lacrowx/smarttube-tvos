@preconcurrency import AVFoundation
import SmartTubeCore

// MARK: - Separate video and audio files played as one

/// A video file and the audio file that goes with it.
struct CompositionFiles {
    let video: URL
    let audio: URL
    /// What both are fetched with.
    let userAgent: String

    var logDescription: String { "video \(video.logDescription), audio \(audio.logDescription)" }
}

enum CompositionError: Error, CustomStringConvertible {
    /// Refused, or not there after this long.
    case tracksNotLoaded(Duration)
    case noTracks
    case trackNotAdded

    var description: String {
        switch self {
        case .tracksNotLoaded(let timeout): "tracks refused or not loaded within \(timeout)"
        case .noTracks: "no tracks in the files"
        case .trackNotAdded: "could not add a track to the composition"
        }
    }
}

extension PlaybackViewModel {
    /// Composes `files` into one asset.
    /// - Parameter cached: see `loadTracks(of:timeout:cached:)`.
    func composition(
        of files: CompositionFiles, timeout: Duration, cached: Bool = false
    ) async throws -> AVComposition {
        let tracks = try await loadTracks(of: files, timeout: timeout, cached: cached)
        guard let video = tracks.video.first, let audio = tracks.audio.first else { throw CompositionError.noTracks }
        let timeRange = CMTimeRange(start: .zero, duration: try await tracks.videoAsset.load(.duration))
        let composition = AVMutableComposition()
        for (track, type) in [(video, AVMediaType.video), (audio, .audio)] {
            guard
                let composed = composition.addMutableTrack(
                    withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw CompositionError.trackNotAdded }
            try composed.insertTimeRange(timeRange, of: track, at: .zero)
        }
        return composition
    }

    /// Loads the tracks of `files`.
    /// - Parameter cached: takes the tracks from `AVAssetTrackCache` when it has them, and keeps
    ///   newly loaded ones there.
    @discardableResult
    func loadTracks(
        of files: CompositionFiles, timeout: Duration, cached: Bool
    ) async throws -> LoadedTracks {
        if cached, let tracks = AVAssetTrackCache.shared.tracks(video: files.video, audio: files.audio) {
            return tracks
        }
        let headers = StreamHeaders(userAgent: files.userAgent)
        // A server can leave the request open for good: the timeout ends that.
        guard
            let tracks = await environment.tracks.load(
                video: AVURLAsset(url: files.video, options: headers.assetOptions),
                audio: AVURLAsset(url: files.audio, options: headers.assetOptions),
                timeout: timeout, clock: environment.clock)
        else { throw CompositionError.tracksNotLoaded(timeout) }
        guard !tracks.video.isEmpty, !tracks.audio.isEmpty else { throw CompositionError.noTracks }
        if cached { AVAssetTrackCache.shared.store(tracks, video: files.video, audio: files.audio) }
        return tracks
    }
}
