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
        _ = try await postTV(endpoint: "subscription/subscribe", body: subscriptionBody(channelId: channelId))
        tubeLog.notice("subscribe channelId=\(channelId, privacy: .public)")
    }

    /// Unsubscribes the signed-in account from a channel (`UC…` ID). Same client as `subscribe`.
    public func unsubscribe(channelId: String) async throws {
        guard authToken != nil else { throw APIError.notAuthenticated }
        _ = try await postTV(endpoint: "subscription/unsubscribe", body: subscriptionBody(channelId: channelId))
        tubeLog.notice("unsubscribe channelId=\(channelId, privacy: .public)")
    }

    /// The TV client context plus `channelIds`, the body both subscription endpoints take.
    func subscriptionBody(channelId: String) -> [String: Any] {
        var body = makeBody(client: tvClientContext)
        body["channelIds"] = [channelId]
        return body
    }

    /// Whether the account subscribes to the video's channel, from a signed-in `/next` response.
    ///
    /// Looks for the subscribe button: the first `subscribeButtonRenderer` with a `subscribed`
    /// flag (when `channelId` is given, one naming another channel is skipped). Failing that, a
    /// `subscriptionStateEntity.subscribed` from `frameworkUpdates` (the newer entity format).
    /// `nil` when the response has neither: the caller then falls back to the subscriptions list.
    /// An anonymous response always says "not subscribed", so only parse signed-in ones.
    nonisolated static func parseSubscribed(from json: [String: Any], channelId: String? = nil) -> Bool? {
        var fromButton: Bool?
        var fromEntity: Bool?
        func walk(_ obj: Any, depth: Int) {
            guard fromButton == nil, depth < 50 else { return }
            if let dict = obj as? [String: Any] {
                if let button = dict["subscribeButtonRenderer"] as? [String: Any],
                    let subscribed = button["subscribed"] as? Bool
                {
                    let owner = button["channelId"] as? String
                    if channelId == nil || owner == nil || owner == channelId {
                        fromButton = subscribed
                        return
                    }
                }
                if fromEntity == nil,
                    let entity = dict["subscriptionStateEntity"] as? [String: Any],
                    let subscribed = entity["subscribed"] as? Bool
                {
                    fromEntity = subscribed
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let array = obj as? [Any] {
                for item in array { walk(item, depth: depth + 1) }
            }
        }
        walk(json, depth: 0)
        return fromButton ?? fromEntity
    }
}
