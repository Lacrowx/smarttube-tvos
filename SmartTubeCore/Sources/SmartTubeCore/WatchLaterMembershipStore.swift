import Foundation
import Observation

// MARK: - WatchLaterMembershipStore
//
// Tracks which video IDs this app has saved to (or removed from) the user's Watch
// Later playlist, so VideoCardView can show a "Saved" indicator on a video's card
// wherever it reappears (Home, Search, a channel page, etc.).
//
// Only reflects videos saved or removed via this app: YouTube feeds carry no per-video Watch Later flag.
@Observable
@MainActor
public final class WatchLaterMembershipStore {
    public static let shared = WatchLaterMembershipStore()

    private static let defaultsKey = "com.smarttube.watchLaterMembership"

    public private(set) var videoIds: Set<String> = []

    /// The videos saved this session, with the setVideoId YouTube returned for them, so they
    /// can be removed again before a listing carries the token (#157).
    private var savedVideos: [String: Video] = [:]
    /// Entry tokens this app has removed this session. A listing that still carries one (the
    /// playing video, a list not reloaded since) must not offer it again; a fresh listing of a
    /// video saved again has a new token.
    private var spentEntryTokens: Set<String> = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        videoIds = Set(defaults.stringArray(forKey: Self.defaultsKey) ?? [])
    }

    private let defaults: UserDefaults

    public func contains(_ videoId: String) -> Bool {
        videoIds.contains(videoId)
    }

    public func markSaved(_ videoId: String) {
        guard videoIds.insert(videoId).inserted else { return }
        persist()
    }

    /// Records a save made from a video card, keeping the video so lists can show it.
    public func markSaved(_ video: Video, setVideoId: String?) {
        var saved = video
        saved.playlistId = "WL"
        // Only Watch Later's own entry token: one the video brought from another playlist
        // would remove nothing (or the wrong entry).
        saved.setVideoId = setVideoId
        savedVideos[video.id] = saved
        markSaved(video.id)
        NotificationCenter.default.post(
            name: .watchLaterDidChange, object: nil, userInfo: ["videoId": video.id, "added": true])
    }

    /// - Parameter entryToken: the token the removal used, which is spent from now on.
    public func markRemoved(_ videoId: String, entryToken: String? = nil) {
        savedVideos[videoId] = nil
        if let entryToken { spentEntryTokens.insert(entryToken) }
        NotificationCenter.default.post(
            name: .watchLaterDidChange, object: nil, userInfo: ["videoId": videoId, "added": false])
        guard videoIds.remove(videoId) != nil else { return }
        persist()
    }

    /// Forgets everything: what it knew belongs to the account that was signed in.
    public func reset() {
        videoIds = []
        savedVideos = [:]
        spentEntryTokens = []
        persist()
    }

    /// The playlist-entry token YouTube returned when this video was saved this session.
    public func setVideoId(for videoId: String) -> String? {
        savedVideos[videoId]?.setVideoId
    }

    private func persist() {
        defaults.set(Array(videoIds), forKey: Self.defaultsKey)
    }
}

// MARK: - Saving and removing
//
// The video card's context menu and the player's More menu both save and remove through these,
// so the request and the bookkeeping above stay in one place.

extension WatchLaterMembershipStore {
    /// The playlist-entry token that removes `video` from Watch Later (removal is keyed by it,
    /// not the video ID — see `InnerTubeAPI.removeFromWatchLater`): the one YouTube returned when
    /// this app saved it this session, else the video's own when it was listed from Watch Later
    /// (unless this app has removed that entry since). `nil` when neither is known.
    public func entryToken(for video: Video, listedInWatchLater: Bool) -> String? {
        if let token = setVideoId(for: video.id) { return token }
        guard listedInWatchLater, let token = video.setVideoId, !spentEntryTokens.contains(token) else { return nil }
        return token
    }

    /// Adds `video` to Watch Later and records it (with its entry token, when YouTube sends one).
    public func save(_ video: Video, api: any InnerTubeAPIProtocol) async throws {
        let setVideoId = try await api.addToWatchLater(videoId: video.id)
        markSaved(video, setVideoId: setVideoId)
    }

    /// The token that takes `video` out of the playlist it is listed in when it moves to another;
    /// nil when it can't move: the queue is no YouTube playlist, and without a token the video
    /// would only be copied.
    public func entryToken(movingOutOf playlistId: String?, _ video: Video) -> String? {
        switch playlistId {
        case nil, CurrentQueueStore.playlistID: nil
        case HomeFeedComposer.watchLaterPlaylistID: entryToken(for: video, listedInWatchLater: true)
        default: video.setVideoId
        }
    }

    /// Removes the Watch Later entry `entryToken` (see `entryToken(for:listedInWatchLater:)`)
    /// and records that `video` is no longer saved.
    public func remove(_ video: Video, entryToken: String, api: any InnerTubeAPIProtocol) async throws {
        try await api.removeFromWatchLater(setVideoId: entryToken)
        markRemoved(video.id, entryToken: entryToken)
    }
}
