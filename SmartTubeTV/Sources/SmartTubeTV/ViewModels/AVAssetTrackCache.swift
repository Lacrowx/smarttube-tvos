import AVFoundation

// MARK: - AVAssetTrackCache
//
// AVAssetTrack is not Sendable: final class + NSLock, @unchecked Sendable like LoadedTracks.

final class AVAssetTrackCache: @unchecked Sendable {
    static let shared = AVAssetTrackCache()
    private init() {}

    private let lock = NSLock()
    private var videoMap: [URL: [AVAssetTrack]] = [:]
    private var audioMap: [URL: [AVAssetTrack]] = [:]

    func videoTracks(for url: URL) -> [AVAssetTrack]? {
        lock.withLock { videoMap[url] }
    }

    func audioTracks(for url: URL) -> [AVAssetTrack]? {
        lock.withLock { audioMap[url] }
    }

    func store(
        videoTracks vt: [AVAssetTrack], audioTracks at: [AVAssetTrack],
        videoURL: URL, audioURL: URL
    ) {
        lock.withLock {
            videoMap[videoURL] = vt
            audioMap[audioURL] = at
        }
    }

    func clear() {
        lock.withLock {
            videoMap.removeAll()
            audioMap.removeAll()
        }
    }
}
