import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Subscribe / unsubscribe

extension InnerTubeAPI {

    /// Subscribes the signed-in account to a channel (`UC…` ID).
    /// TVHTML5 client on youtubei.googleapis.com with the Bearer token and no API key, like the
    /// like and playlist-edit endpoints: the WEB client rejects the TV sign-in's token.
    public func subscribe(channelId: String) async throws {
        guard authToken != nil else { throw APIError.notAuthenticated }
        _ = try await send(
            profile: .tv, endpoint: "subscription/subscribe", body: subscriptionBody(channelId: channelId))
        tubeLog.notice("subscribe channelId=\(channelId, privacy: .public)")
    }

    /// Unsubscribes the signed-in account from a channel (`UC…` ID). Same client as `subscribe`.
    public func unsubscribe(channelId: String) async throws {
        guard authToken != nil else { throw APIError.notAuthenticated }
        _ = try await send(
            profile: .tv, endpoint: "subscription/unsubscribe", body: subscriptionBody(channelId: channelId))
        tubeLog.notice("unsubscribe channelId=\(channelId, privacy: .public)")
    }

    /// The TV client context plus `channelIds`, the body both subscription endpoints take.
    func subscriptionBody(channelId: String) -> [String: Any] {
        var body = makeBody(client: .tv)
        body["channelIds"] = [channelId]
        return body
    }

    /// Whether the account subscribes to the video's channel, from a signed-in `/next` response.
    ///
    /// Looks at the subscribe buttons (`subscribeButtonRenderer.subscribed`; when `channelId` is
    /// given, one naming another channel is skipped), and failing those at the
    /// `subscriptionStateEntity.subscribed` flags from `frameworkUpdates` (the newer format).
    /// `nil` when the response has neither, or when they disagree: a response can carry other
    /// channels' buttons too, and a guess would offer the wrong action. The caller then falls
    /// back to the subscriptions list.
    /// An anonymous response always says "not subscribed", so only parse signed-in ones.
    nonisolated static func parseSubscribed(from json: [String: Any], channelId: String? = nil) -> Bool? {
        var fromButtons = Set<Bool>()
        var fromEntities = Set<Bool>()
        JSONNode(json).forEachObject { object in
            let button = object["subscribeButtonRenderer"]
            if let subscribed = button["subscribed"].bool {
                let owner = button["channelId"].string
                if channelId == nil || owner == nil || owner == channelId { fromButtons.insert(subscribed) }
            }
            if let subscribed = object["subscriptionStateEntity", "subscribed"].bool {
                fromEntities.insert(subscribed)
            }
            return true
        }
        let answers = fromButtons.isEmpty ? fromEntities : fromButtons
        return answers.count == 1 ? answers.first : nil
    }
}
