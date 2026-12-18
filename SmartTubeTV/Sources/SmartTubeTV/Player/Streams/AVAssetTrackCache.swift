import AVFoundation

// MARK: - AVAssetTrackCache
//
// AVAssetTrack is not Sendable: final class + NSLock, @unchecked Sendable like LoadedTracks.

final class AVAssetTrackCache: @unchecked Sendable {
    static let shared = AVAssetTrackCache()
    private init() {}

    private struct Files: Hashable {
        let video: URL
        let audio: URL
    }

    private let lock = NSLock()
    private var loaded: [Files: LoadedTracks] = [:]

    func tracks(video: URL, audio: URL) -> LoadedTracks? {
        lock.withLock { loaded[Files(video: video, audio: audio)] }
    }

    func store(_ tracks: LoadedTracks, video: URL, audio: URL) {
        lock.withLock { loaded[Files(video: video, audio: audio)] = tracks }
    }

    func clear() {
        lock.withLock { loaded.removeAll() }
    }
}
