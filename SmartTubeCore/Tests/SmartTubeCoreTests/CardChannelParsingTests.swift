import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - CardChannelParsingTests
//
// Where each feed names a card's channel. Without its ID a card's menu has no Open Channel,
// Subscribe or Don't Recommend Channel.

@Suite("A card's channel ID")
struct CardChannelParsingTests {

    private func video(_ renderer: String) throws -> Video {
        let json = "{\"contents\": [\(renderer)]}"
        let response = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        return try #require(try InnerTubeAPI().parseVideoGroupForTesting(response, title: nil).videos.first)
    }

    /// A Subscriptions or History tile: the menu's "Go to channel" has the ID, its header the handle.
    private let menuTile = """
        {"tileRenderer": {
          "contentType": "TILE_CONTENT_TYPE_VIDEO",
          "onSelectCommand": {"watchEndpoint": {"videoId": "v1"}},
          "metadata": {"tileMetadataRenderer": {"title": {"simpleText": "Title"}, "lines": [
            {"lineRenderer": {"items": [{"lineItemRenderer": {"text": {"simpleText": "Some Channel"}}}]}}]}},
          "onLongPressCommand": {"showMenuCommand": {
            "subtitle": {"simpleText": "Some Channel • @somechannel"},
            "menu": {"menuRenderer": {"items": [
              {"menuServiceItemRenderer": {"text": {"simpleText": "Save to Watch Later"}}},
              {"menuNavigationItemRenderer": {"navigationEndpoint": {"browseEndpoint": {"browseId": "FElibrary"}}}},
              {"menuNavigationItemRenderer": {"navigationEndpoint": {"browseEndpoint": {"browseId": "UCsome"}}}}
            ]}}}}}}
        """

    @Test("A TV tile's menu: the channel's ID, not its @handle")
    func tileMenu() throws {
        #expect(try video(menuTile).channelId == "UCsome")
    }

    @Test("The channels read from subscription tiles have the same ID")
    func subscribedChannels() throws {
        let response = try #require(
            try JSONSerialization.jsonObject(with: Data("{\"contents\": [\(menuTile)]}".utf8)) as? [String: Any])
        let channels = InnerTubeAPI().parseSubscribedChannels(from: response)
        #expect(channels.map(\.id) == ["UCsome"])
        #expect(channels.map(\.title) == ["Some Channel"])
    }

    @Test("A related video's lockup names the channel only on its avatar")
    func lockupAvatar() throws {
        let lockup = """
            {"lockupViewModel": {
              "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
              "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {
                "watchEndpoint": {"videoId": "v1"}}}}},
              "metadata": {"lockupMetadataViewModel": {
                "title": {"content": "Title"},
                "image": {"decoratedAvatarViewModel": {"rendererContext": {"commandContext": {"onTap": {
                  "innertubeCommand": {"browseEndpoint": {"browseId": "UCrelated"}}}}}}},
                "metadata": {"contentMetadataViewModel": {"metadataRows": [
                  {"metadataParts": [{"text": {"content": "Some Channel"}}]}]}}}}}}
            """
        #expect(try video(lockup).channelId == "UCrelated")
    }
}
