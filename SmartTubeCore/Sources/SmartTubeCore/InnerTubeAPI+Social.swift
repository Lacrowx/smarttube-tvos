import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Social interaction endpoints (like/dislike, next, comments)

extension InnerTubeAPI {

    // MARK: - Like / Dislike

    /// Requires authentication.
    public func like(videoId: String) async throws {
        var body = makeBody(client: .tv)
        body["target"] = ["videoId": videoId]
        _ = try await send(profile: .tv, endpoint: "like/like", body: body)
    }

    /// Requires authentication.
    public func dislike(videoId: String) async throws {
        var body = makeBody(client: .tv)
        body["target"] = ["videoId": videoId]
        _ = try await send(profile: .tv, endpoint: "like/dislike", body: body)
    }

    /// Requires authentication.
    public func removeLike(videoId: String) async throws {
        var body = makeBody(client: .tv)
        body["target"] = ["videoId": videoId]
        _ = try await send(profile: .tv, endpoint: "like/removelike", body: body)
    }

    /// Adds a video to the authenticated user's Watch Later playlist.
    /// Uses the TVHTML5 client's `browse_edit_playlist` endpoint with ACTION_ADD_VIDEO.
    /// Requires authentication.
    ///
    /// Returns the new entry's `setVideoId` when the response carries one
    /// (`playlistEditResults[].playlistEditVideoAddedResultData.setVideoId`), so a video shown
    /// in the Watch Later list before YouTube's index catches up can still be removed (#157).
    @discardableResult
    public func addToWatchLater(videoId: String) async throws -> String? {
        var body = makeBody(client: .tv)
        body["playlistId"] = PlaylistInfo.watchLaterID
        body["actions"] = [["addedVideoId": videoId, "action": "ACTION_ADD_VIDEO"]]
        let response = try await send(profile: .tv, endpoint: "browse/edit_playlist", body: body)
        let setVideoId = TileRenderer.playlistEntryToken(in: JSONNode(response))
        tubeLog.notice(
            "addToWatchLater videoId=\(videoId, privacy: .public) setVideoId=\(setVideoId ?? "nil", privacy: .public)")
        return setVideoId
    }

    /// Removal is keyed by `setVideoId` (the playlist-entry token), not the video ID: a playlist can hold a
    /// video twice, and a raw `removedVideoId` is silently ignored (#122).
    /// Requires authentication.
    public func removeFromWatchLater(setVideoId: String) async throws {
        var body = makeBody(client: .tv)
        body["playlistId"] = PlaylistInfo.watchLaterID
        body["actions"] = [["setVideoId": setVideoId, "action": "ACTION_REMOVE_VIDEO"]]
        _ = try await send(profile: .tv, endpoint: "browse/edit_playlist", body: body)
        tubeLog.notice("removeFromWatchLater setVideoId=\(setVideoId, privacy: .public)")
    }

    /// Adds a video to an arbitrary user playlist (#8). Same mechanics as `addToWatchLater`,
    /// generalized to any `playlistId` from `fetchUserPlaylists()`.
    /// Requires authentication.
    public func addToPlaylist(playlistId: String, videoId: String) async throws {
        var body = makeBody(client: .tv)
        body["playlistId"] = playlistId
        body["actions"] = [["addedVideoId": videoId, "action": "ACTION_ADD_VIDEO"]]
        _ = try await send(profile: .tv, endpoint: "browse/edit_playlist", body: body)
        tubeLog.notice("addToPlaylist playlistId=\(playlistId, privacy: .public) videoId=\(videoId, privacy: .public)")
    }

    /// Removes a video from an arbitrary user playlist (#8). Same mechanics as
    /// `removeFromWatchLater` — keyed by `setVideoId`, not the raw video ID (see that
    /// function's doc comment for why).
    /// Requires authentication.
    public func removeFromPlaylist(playlistId: String, setVideoId: String) async throws {
        var body = makeBody(client: .tv)
        body["playlistId"] = playlistId
        body["actions"] = [["setVideoId": setVideoId, "action": "ACTION_REMOVE_VIDEO"]]
        _ = try await send(profile: .tv, endpoint: "browse/edit_playlist", body: body)
        tubeLog.notice(
            "removeFromPlaylist playlistId=\(playlistId, privacy: .public) setVideoId=\(setVideoId, privacy: .public)"
        )
    }

    /// Sends a feed feedback signal to YouTube.
    /// Used for "Not interested", "Don't like this video", and "Don't recommend channel" —
    /// all three actions share this endpoint and differ only in their `feedbackToken`.
    /// Tokens are parsed from `videoRenderer.menu.menuRenderer.items` in the feed response.
    /// Requires authentication.
    public func sendFeedback(token: String) async throws {
        var body = makeBody(client: .tv)
        body["feedbackTokens"] = [token]
        _ = try await send(profile: .tv, endpoint: "feedback", body: body)
        tubeLog.notice("sendFeedback token=\(token.prefix(20), privacy: .public)…")
    }

    /// Sends a feed feedback signal when no pre-fetched token is available.
    ///
    /// The TV client home feed omits per-video feedback menu items, so
    /// `Video.notInterestedToken` / `dontLikeToken` / `hideChannelToken` are `nil`
    /// for authenticated home-feed results. This method fetches the token on-demand
    /// via a WEB client `/next` request for the given video, then calls `sendFeedback`.
    ///
    /// - Parameters:
    ///   - iconType: The InnerTube icon type string identifying the action:
    ///     `"NOT_INTERESTED"`, `"DISLIKE"`, or `"BLOCK_CHANNEL"`.
    ///
    /// If YouTube's response does not include a matching token, the method returns
    /// silently (it logs a warning but does not throw) so the caller's hide-from-feed
    /// notification can still be posted.
    public func sendFeedbackForVideo(videoId: String, iconType: String) async throws {
        var body = makeBody(client: .web)
        body["videoId"] = videoId
        let nextData = try await send(profile: .web, endpoint: "next", body: body)
        guard let token = parseFeedbackToken(iconType: iconType, from: nextData) else {
            tubeLog.warning(
                "sendFeedbackForVideo: no \(iconType, privacy: .public) token in /next for videoId=\(videoId, privacy: .public)"
            )
            return
        }
        try await sendFeedback(token: token)
    }

    /// Sends feedback for `video`: its own token first, then the TV home tile's feedback panel
    /// (`get_panel`, the format YouTube moved to in September 2026), then the `/next` lookup.
    public func sendFeedback(for video: Video, iconType: String) async throws {
        if let token = video.feedbackToken(iconType: iconType) {
            try await sendFeedback(token: token)
            return
        }
        if let panel = video.feedbackPanel, iconType != "DISLIKE" {
            let tokens = try? await fetchFeedbackPanelTokens(panel)
            let token = iconType == "BLOCK_CHANNEL" ? tokens?.dontRecommendChannel : tokens?.notInterested
            if let token {
                try await sendFeedback(token: token)
                return
            }
            tubeLog.warning(
                "sendFeedback: feedback panel had no \(iconType, privacy: .public) token for videoId=\(video.id, privacy: .public)"
            )
        }
        try await sendFeedbackForVideo(videoId: video.id, iconType: iconType)
    }

    /// Loads a TV home tile's feedback panel and returns its tokens. Requires authentication.
    public func fetchFeedbackPanelTokens(_ panel: FeedbackPanelRef) async throws -> FeedbackPanelTokens {
        var body = makeBody(client: .tv)
        body["panelId"] = panel.panelId
        body["params"] = panel.params
        let json = try await send(profile: .tv, endpoint: "get_panel", body: body)
        return FeedbackPanelTokens.parse(panelResponse: json)
    }

    // MARK: - Comments

    /// The next page of comments, from a page's `continuation`. Also a comment's replies, from
    /// its `repliesContinuation`: they come back in the same shape, with a next-page token too.
    public func fetchMoreComments(continuation: String) async throws -> CommentsPage {
        let body = makeBody(client: .web, continuationToken: continuation)
        let data = try await send(profile: .web, endpoint: "next", body: body)
        return try await parsed(data) {
            CommentsPage(
                comments: self.parseComments(from: $0), continuation: Self.parseCommentsNextPageToken(from: $0))
        }
    }
}
