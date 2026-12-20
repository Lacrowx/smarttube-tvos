import Foundation
import os

private let actionsLog = ViewModelLogger(category: "PlaylistActions")

// MARK: - PlaylistActions
//
// Saving a video to Watch Later or a playlist, and taking it off again, for every menu that offers
// it: the request, what this app remembers of Watch Later, and what to tell the viewer.

@MainActor
public struct PlaylistActions {

    /// What the viewer is told: a card's menu shows an alert, the player one line over the video.
    public struct Outcome: Equatable, Sendable {
        public let title: String
        public let message: String
        public let notice: String
    }

    /// What a playlist picked from the list is for.
    public enum Mode: Sendable {
        /// A card's "Copy to Playlist".
        case copy
        /// A card's "Move to Playlist": the video leaves the playlist it is listed in.
        case move
        /// The player's "Save to Playlist…": adds, like `copy`.
        case save
    }

    private let api: any InnerTubeAPIProtocol
    private let watchLater: WatchLaterMembershipStore

    public init(api: any InnerTubeAPIProtocol, watchLater: WatchLaterMembershipStore = .shared) {
        self.api = api
        self.watchLater = watchLater
    }

    // MARK: - Watch Later

    public func saveToWatchLater(_ video: Video) async -> Outcome {
        do {
            try await watchLater.save(video, api: api)
            return success(
                String(localized: "Saved to Watch Later"),
                String(localized: "\"\(video.title)\" was added to your Watch Later playlist."))
        } catch {
            return failure(String(localized: "Could Not Save"), error)
        }
    }

    /// `entryToken`: see `WatchLaterMembershipStore.entryToken(for:listedInWatchLater:)`.
    public func removeFromWatchLater(_ video: Video, entryToken: String?) async -> Outcome {
        do {
            guard let entryToken else { throw Self.missingEntry(of: video) }
            try await watchLater.remove(video, entryToken: entryToken, api: api)
            return success(
                String(localized: "Removed from Watch Later"),
                String(localized: "\"\(video.title)\" was removed from your Watch Later playlist."))
        } catch {
            return failure(String(localized: "Could Not Remove"), error)
        }
    }

    // MARK: - Playlists

    /// - Parameter source: the playlist `video` is listed in, which `.move` takes it out of.
    public func add(_ video: Video, to playlist: PlaylistInfo, mode: Mode, source: String?) async -> Outcome {
        do {
            let entryToken = watchLater.entryToken(movingOutOf: source, video)
            if mode == .move, entryToken == nil { throw Self.missingEntry(of: video) }
            if playlist.id == PlaylistInfo.watchLaterID {
                try await watchLater.save(video, api: api)
            } else {
                try await api.addToPlaylist(playlistId: playlist.id, videoId: video.id)
            }
            if mode == .move, let source, let entryToken {
                try await api.removeFromPlaylist(playlistId: source, setVideoId: entryToken)
                if source == PlaylistInfo.watchLaterID {
                    watchLater.markRemoved(video.id, entryToken: entryToken)
                } else {
                    NotificationCenter.default.post(
                        name: .playlistEntryDidLeave, object: nil,
                        userInfo: ["playlistId": source, "entryToken": entryToken])
                }
            }
            let title = String(localized: "Added to Playlist")
            return success(
                title, String(localized: "\"\(video.title)\" was added to \"\(playlist.title)\"."),
                notice: title + ": " + playlist.title)
        } catch {
            return failure(
                mode == .save
                    ? String(localized: "Could Not Add to Playlist") : String(localized: "Could Not Update Playlist"),
                error)
        }
    }

    // MARK: - Outcomes

    private static func missingEntry(of video: Video) -> APIError {
        .unavailable(String(localized: "Missing playlist entry information for \"\(video.title)\"."))
    }

    private func success(_ title: String, _ message: String, notice: String? = nil) -> Outcome {
        Outcome(title: title, message: message, notice: notice ?? title)
    }

    private func failure(_ title: String, _ error: any Error) -> Outcome {
        let reason = error.localizedDescription
        actionsLog.error("\(title): \(reason)")
        return Outcome(title: title, message: reason, notice: title + ": " + reason)
    }
}
