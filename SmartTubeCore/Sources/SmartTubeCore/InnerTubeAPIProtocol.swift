import Foundation
import os

private let protocolLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - InnerTubeAPIProtocol
//
// The dependency interface for the feed ViewModels (Home, Browse, Search,
// Playlist) and the player.  Decouples them from the concrete InnerTubeAPI actor
// so they can be injected with a mock in unit tests.
//
// All methods are declared `async` (matching how ViewModels call them).
// A synchronous actor method satisfies an `async` protocol requirement in
// Swift — the actor's isolation guarantees safe concurrent access.

public protocol InnerTubeAPIProtocol: AnyObject, Sendable {

    // MARK: Auth
    func setAuthToken(_ token: String?) async

    // MARK: Home / browse
    func fetchHome(continuationToken: String?) async throws -> VideoGroup
    func fetchHomeRows(continuationToken: String?) async throws -> [VideoGroup]
    func fetchSubscriptions(continuationToken: String?) async throws -> VideoGroup
    func fetchHistory(continuationToken: String?) async throws -> VideoGroup
    func fetchShorts() async throws -> VideoGroup
    func fetchShortsMore(continuationToken: String) async throws -> VideoGroup
    func fetchMusic() async throws -> VideoGroup
    func fetchGaming() async throws -> VideoGroup
    func fetchNews() async throws -> VideoGroup
    func fetchLive() async throws -> VideoGroup
    func fetchSports() async throws -> VideoGroup

    // MARK: Library
    func fetchUserPlaylists() async throws -> [PlaylistInfo]
    /// Adds a video to one of the signed-in account's playlists.
    func addToPlaylist(playlistId: String, videoId: String) async throws
    /// Removes a playlist entry (`setVideoId` names the entry, not the video).
    func removeFromPlaylist(playlistId: String, setVideoId: String) async throws
    func fetchSubscribedChannels() async throws -> [Channel]
    /// Subscribes the signed-in account to a channel (`UC…` ID).
    func subscribe(channelId: String) async throws
    /// Unsubscribes the signed-in account from a channel (`UC…` ID).
    func unsubscribe(channelId: String) async throws

    // MARK: Watch next
    func fetchNextInfo(videoId: String) async throws -> NextInfo

    // MARK: Channel
    func fetchChannelThumbnailURL(channelId: String) async throws -> URL?
    func fetchChannel(channelId: String) async throws -> (channel: Channel, videos: VideoGroup)
    func fetchChannelVideos(channelId: String, continuationToken: String?) async throws -> VideoGroup

    // MARK: Search
    func search(query: String, continuationToken: String?, filter: SearchFilter) async throws -> VideoGroup
    func fetchSearchSuggestions(query: String) async throws -> [String]

    // MARK: Playlist
    func fetchPlaylistVideos(playlistId: String, continuationToken: String?) async throws -> VideoGroup

    // MARK: Playlist editing
    @discardableResult
    func addToWatchLater(videoId: String) async throws -> String?
    func removeFromWatchLater(setVideoId: String) async throws

    // MARK: Playback (the player's stream requests, tracking and video actions)
    func fetchPlayerInfo(videoId: String) async throws -> PlayerInfo
    func fetchPlayerInfoVisionOS(videoId: String) async throws -> PlayerInfo
    func fetchPlayerInfoAndroidVR(videoId: String) async throws -> PlayerInfo
    func fetchPlayerInfoAndroid(videoId: String) async throws -> PlayerInfo
    func fetchPlayerInfoTVSamsungSignedIn(videoId: String, signatureTimestamp: Int) async throws -> PlayerInfo
    func fetchEndCards(videoId: String) async throws -> [EndCard]
    func fetchAuthenticatedTrackingURLs(videoId: String) async -> PlaybackTrackingURLs?
    // swiftlint:disable:next function_parameter_count
    func reportPlaybackStarted(
        videoId: String, cpn: String, trackingURLs: PlaybackTrackingURLs?, lengthSeconds: TimeInterval,
        startPosition: TimeInterval, final: Bool) async
    // swiftlint:disable:next function_parameter_count
    func reportWatchtime(
        videoId: String, cpn: String, trackingURLs: PlaybackTrackingURLs?, lengthSeconds: TimeInterval,
        segmentStart: TimeInterval, segmentEnd: TimeInterval, final: Bool) async
    func like(videoId: String) async throws
    func dislike(videoId: String) async throws
    func removeLike(videoId: String) async throws
    func fetchComments(videoId: String) async throws -> CommentsPage
    func fetchMoreComments(continuation: String) async throws -> CommentsPage
}

// MARK: - Default-parameter convenience wrappers

public extension InnerTubeAPIProtocol {

    /// Fetches the flat recommended home feed from the first page.
    func fetchHome() async throws -> VideoGroup {
        try await fetchHome(continuationToken: nil)
    }

    /// Fetches the home-feed row shelves from the first page.
    func fetchHomeRows() async throws -> [VideoGroup] {
        try await fetchHomeRows(continuationToken: nil)
    }

    /// Fetches the subscriptions feed from the first page.
    func fetchSubscriptions() async throws -> VideoGroup {
        try await fetchSubscriptions(continuationToken: nil)
    }

    /// Fetches the watch history from the first page.
    func fetchHistory() async throws -> VideoGroup {
        try await fetchHistory(continuationToken: nil)
    }

    /// Searches using default filter and no continuation.
    func search(query: String) async throws -> VideoGroup {
        try await search(query: query, continuationToken: nil, filter: .default)
    }
}

// MARK: - Player info with the VisionOS stand-in

public extension InnerTubeAPIProtocol {

    /// The iOS client's answer, or VisionOS's when YouTube gives the iOS client formats without
    /// any URL. `visionOS` is only called in that case.
    /// Throws VisionOS's `ipBlocked`, so the caller takes its route for a blocked network.
    func fetchPlayerInfo(
        videoId: String, withoutURLs visionOS: @Sendable () async -> Result<PlayerInfo, any Error>
    ) async throws -> (info: PlayerInfo, isVisionOS: Bool) {
        do {
            return (try await fetchPlayerInfo(videoId: videoId), false)
        } catch let error as APIError where error.isMissingStreamURLs {
            protocolLog.notice("iOS answer has no URLs for \(videoId, privacy: .public) — using VisionOS")
            switch await visionOS() {
            case .success(let info): return (info, true)
            case .failure(let blocked as APIError):
                if case .ipBlocked = blocked { throw blocked }
                throw error
            case .failure: throw error
            }
        }
    }
}

// MARK: - InnerTubeAPI conformance

extension InnerTubeAPI: InnerTubeAPIProtocol {}
