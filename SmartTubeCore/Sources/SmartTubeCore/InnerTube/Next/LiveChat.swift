import Foundation

// MARK: - Models

/// A message of a live stream's chat.
public struct LiveChatMessage: Sendable, Equatable, Identifiable {
    public enum Part: Sendable, Equatable {
        case text(String)
        /// A channel's own emoji, or a paid sticker.
        case emoji(name: String, imageURL: URL)
    }

    public enum Role: String, Sendable {
        case owner, moderator, member
    }

    public let id: String
    public let author: String
    public let authorChannelId: String?
    public let authorAvatarURL: URL?
    public let role: Role?
    public let parts: [Part]
    /// What a paid message cost, as YouTube writes it.
    public let amount: String?
}

/// What came in since the page before.
public struct LiveChatPage: Sendable {
    public let messages: [LiveChatMessage]
    /// Messages a moderator took back, and the channels whose every message was.
    public let removedMessageIds: [String]
    public let removedAuthorChannelIds: [String]
    /// nil once the chat has ended.
    public let continuation: String?
    /// How long YouTube wants the next request to wait.
    public let delay: Duration
}

// MARK: - Requests

extension InnerTubeAPI {

    /// The latest messages of a live stream's chat; nil when it has none.
    public func fetchLiveChat(videoId: String) async throws -> LiveChatPage? {
        var body = makeBody(client: .web)
        body["videoId"] = videoId
        let next = try await send(profile: .web, endpoint: "next", body: body)
        guard let token = try await parsed(next, { Self.parseLiveChatToken(from: $0) }) else { return nil }
        return try await fetchMoreLiveChat(continuation: token)
    }

    /// The messages since the page `continuation` came with.
    public func fetchMoreLiveChat(continuation: String) async throws -> LiveChatPage {
        let body = makeBody(client: .web, continuationToken: continuation)
        let answer = try await send(profile: .web, endpoint: "live_chat/get_live_chat", body: body)
        return try await parsed(answer) { Self.parseLiveChat(from: $0) }
    }
}

// MARK: - Parsing

extension InnerTubeAPI {
    private static let defaultLiveChatDelay = 5000

    /// The chat of a running stream; a recording's replay follows the playhead, which this doesn't.
    static func parseLiveChatToken(from json: [String: Any]) -> String? {
        let chat = JSONNode(json)[
            "contents", "twoColumnWatchNextResults", "conversationBar", "liveChatRenderer"]
        guard chat["isReplay"].bool != true else { return nil }
        return nextLiveChat(in: chat)?["continuation"].string
    }

    static func parseLiveChat(from json: [String: Any]) -> LiveChatPage {
        let chat = JSONNode(json)["continuationContents", "liveChatContinuation"]
        let next = nextLiveChat(in: chat)
        let actions = chat["actions"].list
        return LiveChatPage(
            messages: actions.compactMap { liveChatMessage($0["addChatItemAction", "item"]) },
            removedMessageIds: actions.compactMap { $0["removeChatItemAction", "targetItemId"].string },
            removedAuthorChannelIds: actions.compactMap {
                $0["removeChatItemByAuthorAction", "externalChannelId"].string
            },
            continuation: next?["continuation"].string,
            delay: .milliseconds(next?["timeoutMs"].int ?? defaultLiveChatDelay))
    }

    /// The token and the waiting time are in an object named after how YouTube's page is told of news.
    private static func nextLiveChat(in chat: JSONNode) -> JSONNode? {
        chat["continuations"].list.lazy.compactMap { $0.object?.values.first }.map { JSONNode($0) }.first
    }

    private static func liveChatMessage(_ item: JSONNode) -> LiveChatMessage? {
        let kinds = [
            "liveChatTextMessageRenderer", "liveChatPaidMessageRenderer", "liveChatPaidStickerRenderer",
            "liveChatMembershipItemRenderer",
        ]
        guard let message = kinds.lazy.map({ item[$0] }).first(where: \.exists), let id = message["id"].string
        else { return nil }
        let text = message["message"].exists ? message["message"] : message["headerSubtext"]
        let sticker = message["sticker", "thumbnails"].lastImageURL.map {
            LiveChatMessage.Part.emoji(name: "", imageURL: $0)
        }
        return LiveChatMessage(
            id: id, author: message["authorName"].text ?? "",
            authorChannelId: message["authorExternalChannelId"].string,
            authorAvatarURL: message["authorPhoto", "thumbnails"].lastImageURL,
            role: liveChatRole(message["authorBadges"].list), parts: sticker.map { [$0] } ?? liveChatParts(text),
            amount: message["purchaseAmountText"].text)
    }

    private static func liveChatRole(_ badges: [JSONNode]) -> LiveChatMessage.Role? {
        let badges = badges.map { $0["liveChatAuthorBadgeRenderer"] }
        let icons = badges.compactMap { $0["icon", "iconType"].string }
        if icons.contains("OWNER") { return .owner }
        if icons.contains("MODERATOR") { return .moderator }
        return badges.contains { $0["customThumbnail"].exists } ? .member : nil
    }

    private static func liveChatParts(_ text: JSONNode) -> [LiveChatMessage.Part] {
        guard text["runs"].exists else { return text.text.map { [.text($0)] } ?? [] }
        return text["runs"].list.compactMap { run in
            let emoji = run["emoji"]
            guard emoji.exists else { return run["text"].string.map { .text($0) } }
            if emoji["isCustomEmoji"].bool == true, let image = emoji["image", "thumbnails"].lastImageURL {
                return .emoji(name: emoji["shortcuts"].list.first?.string ?? "", imageURL: image)
            }
            // The ID of one of Unicode's is the character itself.
            return emoji["emojiId"].string.map { .text($0) }
        }
    }
}
