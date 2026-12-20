import Foundation

// MARK: - Feedback panel (TV home "Not interested" / "Don't recommend channel" / "Go to channel")

/// Since September 2026 the TV home feed no longer puts feedback tokens on its tiles. A tile's
/// long-press command instead opens an engagement panel (`get_panel`) whose menu holds the
/// "Not interested" and "Don't recommend channel" tokens and the channel's ID, which the tile
/// doesn't have either. This is the reference needed to load that panel. Ported from SmartTube for Android.
public struct FeedbackPanelRef: Hashable, Codable, Sendable {
    /// `showEngagementPanelEndpoint.identifier.tag`, e.g. `PAcontext_menu`.
    public let panelId: String
    /// `showEngagementPanelEndpoint.globalConfiguration.params`.
    public let params: String

    public init(panelId: String, params: String) {
        self.panelId = panelId
        self.params = params
    }

    /// Reads the reference from a TV `tileRenderer`'s `onLongPressCommand`.
    public static func parse(fromTile tile: [String: Any]) -> FeedbackPanelRef? {
        let endpoint = JSONNode(tile)["onLongPressCommand", "showEngagementPanelEndpoint"]
        guard let panelId = endpoint["identifier", "tag"].string, !panelId.isEmpty,
            let params = endpoint["globalConfiguration", "params"].string, !params.isEmpty
        else { return nil }
        return FeedbackPanelRef(panelId: panelId, params: params)
    }
}

/// The feedback tokens and the channel found in a `get_panel` response.
public struct FeedbackPanelTokens: Equatable, Sendable {
    /// "Not interested": the menu item's tap command is a `feedbackEndpoint`.
    public var notInterested: String?
    /// "Don't recommend channel": the tap opens a confirmation popup whose button carries the
    /// `feedbackEndpoint`.
    public var dontRecommendChannel: String?
    /// "Go to channel": the tap closes the panel and opens the channel's `browseEndpoint`.
    public var channelId: String?

    public init(notInterested: String? = nil, dontRecommendChannel: String? = nil, channelId: String? = nil) {
        self.notInterested = notInterested
        self.dontRecommendChannel = dontRecommendChannel
        self.channelId = channelId
    }

    /// Parses `content.engagementPanelSectionListRenderer.content.listViewModel.listItems`.
    public static func parse(panelResponse json: [String: Any]) -> FeedbackPanelTokens {
        let list = JSONNode(json)["content", "engagementPanelSectionListRenderer", "content", "listViewModel"]
        var tokens = FeedbackPanelTokens()
        for item in list["listItems"].list {
            let command = item["listItemViewModel", "rendererContext", "commandContext", "onTap", "innertubeCommand"]
            if let token = command.feedbackToken {
                tokens.notInterested = tokens.notInterested ?? token
            } else if let token = command["openPopupAction"].find(\.feedbackToken) {
                tokens.dontRecommendChannel = tokens.dontRecommendChannel ?? token
            } else {
                let several = command["commandExecutorCommand", "commands"]
                let commands = several.exists ? several.list : [command]
                tokens.channelId = tokens.channelId ?? commands.lazy.compactMap(\.channelId).first
            }
        }
        return tokens
    }
}

extension JSONNode {
    /// A command: the token of the feedback it sends.
    fileprivate var feedbackToken: String? { self["feedbackEndpoint", "feedbackToken"].string }
}
