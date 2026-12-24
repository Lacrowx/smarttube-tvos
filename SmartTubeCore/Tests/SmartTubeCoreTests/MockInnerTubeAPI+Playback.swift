import Foundation

@testable import SmartTubeCore

// MARK: - MockInnerTubeAPI playback requirements
//
// The feed view model tests never play a video: every stream request fails.

extension MockInnerTubeAPI {
    func fetchPlayerInfo(videoId: String, client: PlayerClient) throws -> PlayerInfo {
        throw APIError.unavailable("mock")
    }
    func fetchSABRInfo(videoId: String, client: PlayerClient) throws -> PlayerInfo {
        throw APIError.unavailable("mock")
    }
    func fetchTVAppVersion() throws -> String { throw APIError.unavailable("mock") }
    func fetchEndCards(videoId: String) throws -> [EndCard] { [] }
    func fetchAuthenticatedTrackingURLs(videoId: String) -> PlaybackTrackingURLs? { nil }
    // swiftlint:disable:next function_parameter_count
    func reportPlaybackStarted(
        videoId: String, cpn: String, trackingURLs: PlaybackTrackingURLs?, lengthSeconds: TimeInterval,
        startPosition: TimeInterval, final: Bool
    ) {}
    // swiftlint:disable:next function_parameter_count
    func reportWatchtime(
        videoId: String, cpn: String, trackingURLs: PlaybackTrackingURLs?, lengthSeconds: TimeInterval,
        segmentStart: TimeInterval, segmentEnd: TimeInterval, final: Bool
    ) {}
    func like(videoId: String) throws {}
    func dislike(videoId: String) throws {}
    func removeLike(videoId: String) throws {}
    func fetchComments(videoId: String) throws -> CommentsPage { throw APIError.unavailable("mock") }
    func fetchMoreComments(continuation: String) throws -> CommentsPage { throw APIError.unavailable("mock") }
    func fetchLiveChat(videoId: String) throws -> LiveChatPage? { nil }
    func fetchMoreLiveChat(continuation: String) throws -> LiveChatPage { throw APIError.unavailable("mock") }
}
