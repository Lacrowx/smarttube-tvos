@preconcurrency import AVFoundation
import SmartTubeCore

// MARK: - Separate video and audio files played as one

/// A video file and the audio file that goes with it.
struct CompositionFiles {
    let video: URL
    let audio: URL
    /// What both are fetched with.
    let userAgent: String
    /// Serves them; nil when AVPlayer loads them itself.
    let server: IPv4StreamServer?

    var logDescription: String { "video \(video.logDescription), audio \(audio.logDescription)" }
}

extension CompositionFiles {
    /// Other files of the answer that plays. The iOS user agent works for Android-signed URLs too
    /// (the Android one caused HTTP 403); `server` sends the headers it was made with instead.
    init(playingAnswersVideo video: URL, audio: URL, through server: IPv4StreamServer?) {
        self.init(
            video: video, audio: audio, userAgent: server?.headers.userAgent ?? InnerTubeClients.iOS.userAgent,
            server: server)
    }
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

extension CompositionFiles {
    /// Composes the files into one asset.
    /// - Parameter cached: see `loadTracks(timeout:cached:in:)`.
    @MainActor
    func composition(
        timeout: Duration, cached: Bool = false, in environment: PlaybackEnvironment
    ) async throws -> AVComposition {
        let tracks = try await loadTracks(timeout: timeout, cached: cached, in: environment)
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

    /// Loads the files' tracks.
    /// - Parameter cached: takes the tracks from `AVAssetTrackCache` when it has them, and keeps
    ///   newly loaded ones there.
    @discardableResult @MainActor
    func loadTracks(
        timeout: Duration, cached: Bool, in environment: PlaybackEnvironment
    ) async throws -> LoadedTracks {
        let video = server?.address(of: video) ?? video
        let audio = server?.address(of: audio) ?? audio
        if cached, let tracks = AVAssetTrackCache.shared.tracks(video: video, audio: audio) {
            return tracks
        }
        let headers = StreamHeaders(userAgent: userAgent)
        // A server can leave the request open for good: the timeout ends that.
        guard
            let tracks = await environment.tracks.load(
                video: AVURLAsset(url: video, options: headers.assetOptions),
                audio: AVURLAsset(url: audio, options: headers.assetOptions),
                timeout: timeout, clock: environment.clock)
        else { throw CompositionError.tracksNotLoaded(timeout) }
        guard !tracks.video.isEmpty, !tracks.audio.isEmpty else { throw CompositionError.noTracks }
        if cached { AVAssetTrackCache.shared.store(tracks, video: video, audio: audio) }
        return tracks
    }
}
