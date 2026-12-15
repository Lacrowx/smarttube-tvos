import Foundation
import Testing

@testable import SmartTubeCore

/// TV home tiles carry "Not interested" / "Don't recommend channel" behind a `get_panel`
/// engagement panel instead of inline tokens.
@Suite("Feedback panel")
struct FeedbackPanelTests {

    private func json(_ text: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    @Test func parsesPanelRefFromTile() throws {
        let tile = try json(
            """
            {"onLongPressCommand": {"showEngagementPanelEndpoint": {
                "identifier": {"tag": "PAcontext_menu"},
                "globalConfiguration": {"params": "abc%3D%3D"}}}}
            """)
        let expected = FeedbackPanelRef(panelId: "PAcontext_menu", params: "abc%3D%3D")
        #expect(FeedbackPanelRef.parse(fromTile: tile) == expected)
    }

    @Test func noPanelRefWithoutEndpoint() throws {
        let tile = try json(#"{"onLongPressCommand": {"showMenuCommand": {}}}"#)
        #expect(FeedbackPanelRef.parse(fromTile: tile) == nil)
    }

    /// Shape of a real `get_panel` response (trimmed): "Play", "Go to channel", "Not interested" with a direct
    /// feedbackEndpoint, and "Don't recommend channel" behind a confirmation popup.
    @Test func parsesTokensFromPanelResponse() throws {
        let response = try json(
            """
            {"content": {"engagementPanelSectionListRenderer": {"content": {"listViewModel": {"listItems": [
              {"listItemViewModel": {"title": {"content": "Play"},
                "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"watchEndpoint": {"videoId": "x"}}}}}}},
              {"listItemViewModel": {"title": {"content": "Go to channel"},
                "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"commandExecutorCommand": {
                  "commands": [{"signalServiceEndpoint": {"signal": "CLIENT_SIGNAL"}},
                    {"browseEndpoint": {"browseId": "UCchannel"}}]}}}}}}},
              {"listItemViewModel": {"title": {"content": "Not interested"},
                "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {
                  "feedbackEndpoint": {"feedbackToken": "NI_TOKEN"}}}}}}},
              {"listItemViewModel": {"title": {"content": "Don't recommend channel"},
                "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"openPopupAction": {"popup": {
                  "overlaySectionRenderer": {"overlay": {"overlayTwoPanelRenderer": {"actionPanel": {"overlayPanelRenderer": {
                    "content": {"overlayPanelItemListRenderer": {"items": [{"compactLinkRenderer": {"serviceEndpoint": {
                      "commandExecutorCommand": {"commands": [{"feedbackEndpoint": {"feedbackToken": "CH_TOKEN"}}]}}}}]}}}}}}}}}}}}}}}
            ]}}}}}
            """)
        let tokens = FeedbackPanelTokens.parse(panelResponse: response)
        let expected = FeedbackPanelTokens(
            notInterested: "NI_TOKEN", dontRecommendChannel: "CH_TOKEN", channelId: "UCchannel")
        #expect(tokens == expected)
    }

    @Test func emptyPanelHasNoTokens() throws {
        let empty = try json("{}")
        #expect(FeedbackPanelTokens.parse(panelResponse: empty) == FeedbackPanelTokens())
    }

    @Test func videoTokenLookupByIconType() {
        let video = Video(
            id: "v", title: "t", channelTitle: "c", notInterestedToken: "a", dontLikeToken: "b", hideChannelToken: "c")
        #expect(video.feedbackToken(iconType: "NOT_INTERESTED") == "a")
        #expect(video.feedbackToken(iconType: "DISLIKE") == "b")
        #expect(video.feedbackToken(iconType: "BLOCK_CHANNEL") == "c")
        #expect(video.feedbackToken(iconType: "OTHER") == nil)
    }
}
