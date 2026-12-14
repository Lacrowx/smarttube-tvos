import Foundation
import Testing

@testable import SmartTubeCore

/// lockupViewModel is also used for playlists and Mixes, whose watchEndpoint opens the first
/// video of the list. They showed up as videos ("Mix – …" cards in Related and search).
/// Live streams carry a LIVE thumbnail badge instead of a length.
@Suite("parseLockupViewModel content type and live badge")
struct LockupContentTypeTests {

    /// A lockup shaped like YouTube's WEB answer. `contentImage` is a JSON object string.
    private func lockupJSON(contentType: String?, watchEndpoint: String, contentImage: String) -> String {
        """
        {
          \(contentType.map { "\"contentType\": \"\($0)\"," } ?? "")
          "contentId": "lockupId",
          "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"watchEndpoint": \(watchEndpoint)}}}},
          "metadata": {"lockupMetadataViewModel": {"title": {"content": "Lockup title"}}},
          "contentImage": \(contentImage)
        }
        """
    }

    private let videoImage = """
        {"thumbnailViewModel": {"image": {"thumbnails": [{"url": "https://i.ytimg.com/vi/v1/hq.jpg"}]},
          "overlays": [{"thumbnailOverlayBadgeViewModel": {"thumbnailBadges": [
            {"thumbnailBadgeViewModel": {"text": "12:34", "badgeStyle": "THUMBNAIL_OVERLAY_BADGE_STYLE_DEFAULT"}}]}}]}}
        """
    private let liveImage = """
        {"thumbnailViewModel": {"image": {"thumbnails": [{"url": "https://i.ytimg.com/vi/v1/hq.jpg"}]},
          "overlays": [{"thumbnailBottomOverlayViewModel": {"badges": [
            {"thumbnailBadgeViewModel": {"text": "LIVE", "badgeStyle": "THUMBNAIL_OVERLAY_BADGE_STYLE_LIVE"}}]}}]}}
        """
    private let collectionImage = """
        {"collectionThumbnailViewModel": {"primaryThumbnail": {"thumbnailViewModel": {
          "image": {"thumbnails": [{"url": "https://i.ytimg.com/vi/v1/hq.jpg"}]}}}}}
        """

    private func parse(_ lockup: String) async throws -> [Video] {
        let json = "{\"contents\": [{\"lockupViewModel\": \(lockup)}]}"
        let response = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        return try await InnerTubeAPI().parseVideoGroupForTesting(response, title: nil).videos
    }

    @Test("a playlist lockup is not parsed as a video")
    func playlistSkipped() async throws {
        let videos = try await parse(
            lockupJSON(
                contentType: "LOCKUP_CONTENT_TYPE_PLAYLIST",
                watchEndpoint: #"{"videoId": "v1", "playlistId": "PLabc"}"#, contentImage: collectionImage))
        #expect(videos.isEmpty)
    }

    @Test("a Mix without a content type is not parsed as a video")
    func mixWithoutContentTypeSkipped() async throws {
        let videos = try await parse(
            lockupJSON(
                contentType: nil, watchEndpoint: #"{"videoId": "v1", "playlistId": "RDv1"}"#,
                contentImage: collectionImage))
        #expect(videos.isEmpty)
    }

    @Test("a video lockup is parsed, also when its watchEndpoint names a playlist")
    func videoParsed() async throws {
        let typed = try await parse(
            lockupJSON(
                contentType: "LOCKUP_CONTENT_TYPE_VIDEO", watchEndpoint: #"{"videoId": "v1"}"#,
                contentImage: videoImage))
        let untyped = try await parse(
            lockupJSON(
                contentType: nil, watchEndpoint: #"{"videoId": "v1", "playlistId": "PLabc"}"#,
                contentImage: videoImage))
        #expect(typed.map(\.id) == ["v1"])
        #expect(typed.first?.isLive == false)
        #expect(typed.first?.duration == 754)
        #expect(untyped.map(\.id) == ["v1"])
    }

    @Test("a LIVE badge marks the video live")
    func liveBadge() async throws {
        let videos = try await parse(
            lockupJSON(
                contentType: "LOCKUP_CONTENT_TYPE_VIDEO", watchEndpoint: #"{"videoId": "v1"}"#,
                contentImage: liveImage))
        #expect(videos.first?.isLive == true)
        #expect(videos.first?.duration == nil)
    }
}
