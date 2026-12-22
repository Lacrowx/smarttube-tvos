import Foundation
import Observation
import os

private let subscriptionLog = Logger(subsystem: appSubsystem, category: "Subscriptions")

// MARK: - SubscriptionStateStore
//
// Whether the signed-in account subscribes to a channel, and the subscribe/unsubscribe action
// shared by the channel page and the player's More menu.
//
// Where the answer comes from, most trusted first:
//   1. A change made in this app since the account was signed in (it is newer than anything
//      YouTube sent before it, including `/next` responses the preload cache kept).
//   2. What the caller read from a signed-in response (`NextInfo.isSubscribed`, the player).
//   3. Membership in the account's subscriptions list (`fetchSubscribedChannels`), loaded once
//      per account. The channel page relies on it: its anonymous WEB browse response always
//      says "not subscribed".

@MainActor
@Observable
public final class SubscriptionStateStore {
    public static let shared = SubscriptionStateStore()

    /// The account's subscriptions list, channel ID → name; `nil` until it loaded.
    public private(set) var listedChannels: [String: String]?
    /// The last attempt to load the list failed (an unknown state then shows as "not subscribed").
    public private(set) var listLoadFailed = false
    /// Changes made in this app: channel ID → subscribed.
    public private(set) var localChanges: [String: Bool] = [:]
    /// Channels with a subscribe/unsubscribe request in flight.
    public private(set) var pending: Set<String> = []

    @ObservationIgnored private let notificationCenter: NotificationCenter
    @ObservationIgnored private var listTask: Task<Void, Never>?
    /// Bumped by `reset()`, so a request or list load from the previous account is dropped.
    @ObservationIgnored private var generation = 0

    public init(notificationCenter: NotificationCenter = .default) {
        self.notificationCenter = notificationCenter
    }

    // MARK: - State

    /// Whether the account subscribes to `channelId`. `reported` is what a signed-in response
    /// said, if anything. `nil` while nothing is known and the list hasn't failed to load.
    public func isSubscribed(to channelId: String, reported: Bool? = nil) -> Bool? {
        if let change = localChanges[channelId] { return change }
        if let reported { return reported }
        if let listedChannels { return listedChannels[channelId] != nil }
        return listLoadFailed ? false : nil
    }

    /// Loads the account's subscriptions list unless it already has (one request at a time).
    public func loadListIfNeeded(api: any InnerTubeAPIProtocol) async {
        guard listedChannels == nil else { return }
        if let listTask {
            await listTask.value
            return
        }
        let generation = self.generation
        let task = Task { [weak self] in
            do {
                let channels = try await api.fetchSubscribedChannels()
                guard let self, generation == self.generation else { return }
                self.updateList(channels)
            } catch {
                guard let self, generation == self.generation else { return }
                self.listLoadFailed = true
                subscriptionLog.error("subscriptions list failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        listTask = task
        await task.value
        if generation == self.generation { listTask = nil }
    }

    /// The account's subscriptions list, from whoever fetched it (the Library's Channels tab too).
    public func updateList(_ channels: [Channel]) {
        listedChannels = Dictionary(channels.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        listLoadFailed = false
    }

    /// Forgets everything: the account signed in or out, or switched channel.
    public func reset() {
        generation += 1
        listTask?.cancel()
        listTask = nil
        listedChannels = nil
        listLoadFailed = false
        localChanges = [:]
        pending = []
    }

    // MARK: - Subscribe / unsubscribe

    /// Subscribes or unsubscribes, showing the new state at once; reverts (and logs) when the
    /// request fails. Returns whether it succeeded. Ignored while a request for the channel is
    /// in flight. `channel` lets lists show a newly subscribed channel without a reload.
    @discardableResult
    public func setSubscribed(
        _ subscribed: Bool, channelId: String, channel: Channel? = nil, api: any InnerTubeAPIProtocol
    ) async -> Bool {
        guard !channelId.isEmpty, !pending.contains(channelId) else { return false }
        let generation = self.generation
        let previous = localChanges[channelId]
        localChanges[channelId] = subscribed
        pending.insert(channelId)
        do {
            if subscribed {
                try await api.subscribe(channelId: channelId)
            } else {
                try await api.unsubscribe(channelId: channelId)
            }
        } catch {
            guard generation == self.generation else { return false }
            pending.remove(channelId)
            localChanges[channelId] = previous
            let action = subscribed ? "subscribe" : "unsubscribe"
            let reason = error.localizedDescription
            subscriptionLog.error("\(action, privacy: .public) \(channelId, privacy: .public) failed, reverted")
            subscriptionLog.error("\(action, privacy: .public) error: \(reason, privacy: .public)")
            return false
        }
        guard generation == self.generation else { return false }
        pending.remove(channelId)
        if subscribed {
            listedChannels?[channelId] = channel?.title ?? ""
        } else {
            listedChannels?[channelId] = nil
        }
        var userInfo: [String: Any] = ["channelId": channelId, "subscribed": subscribed]
        if let channel { userInfo["channel"] = channel }
        notificationCenter.post(name: .subscriptionsDidChange, object: nil, userInfo: userInfo)
        return true
    }

    /// Flips the shown state of `channelId` (unknown counts as not subscribed).
    @discardableResult
    public func toggle(
        channelId: String, reported: Bool? = nil, channel: Channel? = nil, api: any InnerTubeAPIProtocol
    ) async -> Bool {
        let subscribed = isSubscribed(to: channelId, reported: reported) ?? false
        return await setSubscribed(!subscribed, channelId: channelId, channel: channel, api: api)
    }
}
