import Foundation
import Observation

// MARK: - LocalWatchHistoryStore
//
// SmartTube's sign-in (Google device-code flow) yields no YouTube *web* session cookies, so
// YouTube doesn't reliably credit playback to the account's real history even with the
// account-bound tracking added in PR #152. So the app also
// keeps its own on-device history: every video that starts playing (outside Incognito, with
// Watch History enabled) is recorded here and shown at the top of the History tab.
// Nothing here talks to YouTube.

public struct LocalWatchHistoryEntry: Codable, Equatable, Sendable {
    public let video: Video
    public let watchedAt: Date

    public init(video: Video, watchedAt: Date) {
        self.video = video
        self.watchedAt = watchedAt
    }
}

@Observable
@MainActor
public final class LocalWatchHistoryStore {
    public static let shared = LocalWatchHistoryStore()

    public static let maxEntries = 300
    private static let defaultsKey = "com.smarttube.localWatchHistory"

    /// Most recent first, unique by video id.
    public private(set) var entries: [LocalWatchHistoryEntry] = []

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
            let decoded = try? [LocalWatchHistoryEntry].decodeSkippingBadEntries(from: data)
        {
            entries = decoded
        }
    }

    /// Records `video` as watched now, moving it to the front if already present and
    /// evicting the oldest entries beyond `maxEntries`. Only identity/display fields are
    /// kept — per-fetch state like tracking tokens is dropped so stale tokens are never
    /// replayed from disk.
    public func record(_ video: Video, at date: Date = Date()) {
        entries.removeAll { $0.video.id == video.id }
        entries.insert(LocalWatchHistoryEntry(video: video.slimmedForStorage, watchedAt: date), at: 0)
        if entries.count > Self.maxEntries { entries.removeLast(entries.count - Self.maxEntries) }
        persist()
    }

    /// Completes an entry recorded with only the video's ID (a video opened from the Top Shelf
    /// before Home had loaded) once the player has its title, channel, thumbnail and length.
    /// The entry keeps its place and time.
    public func fillIn(_ video: Video) {
        guard !video.title.isEmpty,
            let index = entries.firstIndex(where: { $0.video.id == video.id }),
            entries[index].video.title.isEmpty
        else { return }
        entries[index] = LocalWatchHistoryEntry(video: video.slimmedForStorage, watchedAt: entries[index].watchedAt)
        persist()
    }

    public func clear() {
        entries = []
        persist()
        NotificationCenter.default.post(name: .localWatchHistoryDidClear, object: self)
    }

    /// Videos in the History tab's shape: local entries first (newest first).
    public var videos: [Video] { entries.map(\.video) }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

extension Video {
    /// What a stored list (history, the queue) needs to show and play the video. Stores in
    /// UserDefaults keep this, not the full value: tvOS ends an app whose defaults pass 1 MB.
    var slimmedForStorage: Video {
        Video(
            id: id, title: title, channelTitle: channelTitle,
            channelId: channelId, thumbnailURL: thumbnailURL,
            duration: duration, isLive: isLive, isShort: isShort, badges: badges)
    }
}
