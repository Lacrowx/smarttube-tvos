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

    @Test("A TV tile's menu without an ID: the @handle, not an @ in the name")
    func tileMenuHandle() throws {
        let tile = menuTile.replacingOccurrences(of: "UCsome", with: "FElibrary")
            .replacingOccurrences(of: "Some Channel •", with: "Live @ Home •")
        #expect(try video(tile).channelId == "@somechannel")
    }

    @Test("A TV tile of the related videos: the channel its name opens, not the menu's @handle")
    func tileChannelLine() throws {
        let tile = menuTile.replacingOccurrences(of: "UCsome", with: "FElibrary")
            .replacingOccurrences(
                of: #"{"simpleText": "Some Channel"}"#,
                with: """
                    {"runs": [{"text": "Some Channel",
                      "navigationEndpoint": {"browseEndpoint": {"browseId": "UCrelated"}}}]}
                    """)
        #expect(try video(tile).channelId == "UCrelated")
        #expect(try video(tile).channelTitle == "Some Channel")
    }

    @Test("The channels read from subscription tiles have the same ID")
    func subscribedChannels() throws {
        let response = try #require(
            try JSONSerialization.jsonObject(with: Data("{\"contents\": [\(menuTile)]}".utf8)) as? [String: Any])
        let channels = InnerTubeAPI().parseSubscribedChannels(from: response)
        #expect(channels.map(\.id) == ["UCsome"])
        #expect(channels.map(\.title) == ["Some Channel"])
    }

    @Test("The subscriptions feed has a tab for every channel, also those without a new video")
    func subscribedChannelTabs() throws {
        let json = """
            {"tvSecondaryNavSectionRenderer": {"tabs": [
              {"tabRenderer": {
                "title": "All", "endpoint": {"browseEndpoint": {"browseId": "FEsubscriptions"}},
                "content": {"contents": [\(menuTile)]}}},
              {"tabRenderer": {
                "title": "Quiet Channel",
                "thumbnail": {"thumbnails": [{"url": "//yt3.ggpht.com/quiet", "width": 176, "height": 176}]},
                "endpoint": {"browseEndpoint": {
                  "browseId": "FEsubscriptions", "params": "igMaChhVQ2NoYW5uZWwwMDAwMDAwMDAwMDAwMDE%3D"}}}},
              {"tabRenderer": {
                "title": "Busy Channel",
                "endpoint": {"browseEndpoint": {
                  "browseId": "FEsubscriptions", "params": "igMaChhVQ2NoYW5uZWwwMDAwMDAwMDAwMDAwMDI%3D"}}}}
            ]}}
            """
        let response = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let channels = InnerTubeAPI().parseSubscribedChannels(from: response)
        #expect(channels.map(\.id) == ["UCchannel000000000000002", "UCchannel000000000000001"])
        #expect(channels.map(\.title) == ["Busy Channel", "Quiet Channel"])
        #expect(channels.last?.thumbnailURL?.absoluteString == "https://yt3.ggpht.com/quiet")
    }

    @Test("A Short of the subscriptions' Shorts shelf: the channel is only in the menu")
    func shortsShelfTile() throws {
        let short = try video(
            """
            {"tileRenderer": {
              "contentType": "TILE_CONTENT_TYPE_SHORTS",
              "style": "TILE_STYLE_YTLR_SHORTS",
              "contentId": "s1",
              "header": {"tileHeaderRenderer": {"thumbnail": {"thumbnails": [
                {"url": "https://i.ytimg.com/vi/s1/oar2.jpg", "width": 405, "height": 720}]}}},
              "metadata": {"tileMetadataRenderer": {"title": {"simpleText": "A Short"}}},
              "onSelectCommand": {"reelWatchEndpoint": {"videoId": "s1"}},
              "onLongPressCommand": {"showMenuCommand": {
                "subtitle": {"simpleText": "Some Channel • @somechannel"},
                "menu": {"menuRenderer": {"items": [
                  {"menuNavigationItemRenderer": {"navigationEndpoint": {"reelWatchEndpoint": {"videoId": "s1"}}}},
                  {"menuNavigationItemRenderer": {"navigationEndpoint": {"browseEndpoint": {"browseId": "UCsome"}}}}
                ]}}}}}}
            """)
        #expect(short.id == "s1")
        #expect(short.isShort)
        #expect(short.title == "A Short")
        #expect(short.channelTitle == "Some Channel")
        #expect(short.channelId == "UCsome")
        #expect(short.thumbnailURL?.absoluteString == "https://i.ytimg.com/vi/s1/oar2.jpg")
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
