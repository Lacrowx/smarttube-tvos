import Foundation

// MARK: - CurrentQueueStore
//
// Ordered list of videos queued to play one after another; shown in Library as "Current Queue".

public actor CurrentQueueStore: UserDefaultsBackedStore {

    // MARK: - Singleton

    public static let shared = CurrentQueueStore()

    // MARK: - Storage

    static let defaultsKey = "st_current_queue"
    private static let maxCount = 500

    /// The synthetic playlist ID used to tag queued videos. Declared `nonisolated`
    /// so it can be read from any actor context (e.g. @MainActor views) without `await`.
    nonisolated public static let playlistID = "__current_queue__"

    // MARK: - State

    public private(set) var videos: [Video] = []
    /// The queue position the player is on; `nil` when it isn't playing from the queue. Not
    /// saved: after a restart nothing is playing.
    private var playingIndex: Int?
    /// Videos picked with "Play Next" while nothing from the queue was playing, newest first.
    /// The player plays them before its related videos. Not saved, like `playingIndex`.
    private var upNext: [Video] = []
    let defaults: UserDefaults

    // MARK: - Init

    private init() {
        self.defaults = .standard
        if let loaded = Self.loadFrom(.standard) { videos = loaded }
    }

    /// Test-only: a unique `suiteName` isolates the store from shared UserDefaults.
    init(suiteName: String) {
        self.defaults = UserDefaults(suiteName: suiteName) ?? .standard
        if let loaded = Self.loadFrom(self.defaults) { videos = loaded }
    }

    // MARK: - Public API

    /// Appends `video` to the end of the queue. No-op if the queue is at capacity or already contains the video.
    public func append(_ video: Video) {
        guard videos.count < Self.maxCount else { return }
        guard !videos.contains(where: { $0.id == video.id }) else { return }
        videos.append(video)
        persist()
    }

    /// Inserts `video` immediately after `afterIndex` so it plays next.
    /// Pass `-1` to insert at position 0. No-op if already in the queue.
    public func insertNext(_ video: Video, afterIndex: Int) {
        guard videos.count < Self.maxCount else { return }
        guard !videos.contains(where: { $0.id == video.id }) else { return }
        let insertAt = min(afterIndex + 1, videos.count)
        videos.insert(video, at: insertAt)
        persist()
    }

    /// "Play Next": inserts `video` right after the queue video that is playing, or first when
    /// nothing from the queue is playing. The insert is a no-op if the video is already in the
    /// queue. When nothing from the queue is playing, the video also becomes the next one the
    /// player plays (see `takeUpNext(excluding:)`).
    public func insertAfterPlaying(_ video: Video) {
        insertNext(video, afterIndex: playingIndex ?? -1)
        if playingIndex == nil {
            upNext.removeAll { $0.id == video.id }
            upNext.insert(video, at: 0)
        }
    }

    /// Removes and returns the newest "Play Next" pick, skipping `currentID` (the video already
    /// playing). `nil` when there is none.
    public func takeUpNext(excluding currentID: String?) -> Video? {
        upNext.removeAll { $0.id == currentID }
        return upNext.isEmpty ? nil : upNext.removeFirst()
    }

    /// Called by the player for each video it loads: its queue position, or `nil` for a video
    /// that isn't from the queue, and its ID so a "Play Next" pick that is now playing is
    /// forgotten. Playing from the queue hands the order back to the queue.
    public func setPlayingIndex(_ index: Int?, videoId: String? = nil) {
        playingIndex = index
        if index != nil {
            upNext = []
        } else if let videoId {
            upNext.removeAll { $0.id == videoId }
        }
    }

    public func clear() {
        videos = []
        playingIndex = nil
        upNext = []
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    /// Atomically replaces the queue with `newVideos`, preserving playlist order
    /// and allowing duplicate video IDs (a real playlist can contain the same video
    /// at two different positions). Caps at `maxCount`. Persists immediately.
    public func replaceAll(with newVideos: [Video]) {
        videos = Array(newVideos.prefix(Self.maxCount))
        playingIndex = nil
        upNext = []
        persist()
    }

    /// `replaceAll` for a list that may be longer than the queue holds: keeps the part around
    /// `index` and returns where `newVideos[index]` is in the queue.
    public func replaceAll(with newVideos: [Video], around index: Int) -> Int {
        let start = min(max(index - Self.maxCount / 2, 0), max(newVideos.count - Self.maxCount, 0))
        replaceAll(with: Array(newVideos[start...]))
        return index - start
    }

    // MARK: - Playlist adapter

    /// Returns the video at `index` tagged with the queue's synthetic `playlistId`
    /// and the correct `playlistIndex`. This is what the player receives.
    public func videoAt(index: Int) -> Video? {
        guard videos.indices.contains(index) else { return nil }
        var copy = videos[index]
        copy.playlistId = Self.playlistID
        copy.playlistIndex = index
        return copy
    }

    /// The queue's entry for `video` as a page listed it, which may be out of date: at the index
    /// it was listed with if it is still there, else the first with its ID. A video no longer in
    /// the queue comes back without a place in it.
    public func entry(for video: Video) -> Video {
        if let index = video.playlistIndex, let listed = videoAt(index: index), listed.id == video.id {
            return listed
        }
        if let index = videos.firstIndex(where: { $0.id == video.id }), let moved = videoAt(index: index) {
            return moved
        }
        var single = video
        single.playlistId = nil
        single.playlistIndex = nil
        return single
    }

    /// Returns all queue videos after `index`, each tagged with `playlistId` and `playlistIndex`.
    /// Used by shuffle logic in `PlaybackViewModel` to pick a random remaining video.
    public func remainingVideos(after index: Int) -> [Video] {
        let startIdx = index + 1
        guard startIdx < videos.count else { return [] }
        return (startIdx..<videos.count).map { i in
            var copy = videos[i]
            copy.playlistId = Self.playlistID
            copy.playlistIndex = i
            return copy
        }
    }

    // MARK: - UserDefaultsBackedStore

    /// Saved slim; the full values stay in memory for this session.
    func encodedValue() -> [Video] { videos.map(\.slimmedForStorage) }
}
