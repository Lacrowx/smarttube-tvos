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
        guard
            let endpoint = (tile["onLongPressCommand"] as? [String: Any])?["showEngagementPanelEndpoint"]
                as? [String: Any],
            let panelId = (endpoint["identifier"] as? [String: Any])?["tag"] as? String,
            let params = (endpoint["globalConfiguration"] as? [String: Any])?["params"] as? String,
            !panelId.isEmpty, !params.isEmpty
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
        let listPath = ["content", "engagementPanelSectionListRenderer", "content", "listViewModel"]
        let items = dictionary(json, at: listPath)?["listItems"] as? [[String: Any]] ?? []
        let commandPath = ["listItemViewModel", "rendererContext", "commandContext", "onTap", "innertubeCommand"]
        var tokens = FeedbackPanelTokens()
        for item in items {
            guard let command = dictionary(item, at: commandPath) else { continue }
            if let token = (command["feedbackEndpoint"] as? [String: Any])?["feedbackToken"] as? String {
                tokens.notInterested = tokens.notInterested ?? token
            } else if let popup = command["openPopupAction"], let token = firstFeedbackToken(in: popup) {
                tokens.dontRecommendChannel = tokens.dontRecommendChannel ?? token
            } else {
                let executor = command["commandExecutorCommand"] as? [String: Any]
                let commands = executor?["commands"] as? [[String: Any]] ?? [command]
                tokens.channelId =
                    tokens.channelId ?? commands.lazy.compactMap { InnerTubeAPI.channelBrowseId(in: $0) }.first
            }
        }
        return tokens
    }

    private static func dictionary(_ root: [String: Any], at path: [String]) -> [String: Any]? {
        var current: [String: Any]? = root
        for key in path { current = current?[key] as? [String: Any] }
        return current
    }

    private static func firstFeedbackToken(in value: Any, depth: Int = 0) -> String? {
        guard depth < 20 else { return nil }
        if let dict = value as? [String: Any] {
            if let token = (dict["feedbackEndpoint"] as? [String: Any])?["feedbackToken"] as? String {
                return token
            }
            for child in dict.values {
                if let token = firstFeedbackToken(in: child, depth: depth + 1) { return token }
            }
        } else if let array = value as? [Any] {
            for child in array {
                if let token = firstFeedbackToken(in: child, depth: depth + 1) { return token }
            }
        }
        return nil
    }
}
