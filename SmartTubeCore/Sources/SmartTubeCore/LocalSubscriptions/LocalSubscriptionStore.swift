import Foundation

// MARK: - LocalSubscriptionStore
//
// Locally followed channels in UserDefaults as JSON, keyed by channel ID; RSS refreshes update title and
// thumbnail in one save.

public actor LocalSubscriptionStore: UserDefaultsBackedStore {

    // MARK: - Singleton

    public static let shared = LocalSubscriptionStore()

    // MARK: - Storage key

    static let defaultsKey = "st_local_subscriptions"

    // MARK: - State

    private var channels: [String: LocalChannel] = [:]
    let defaults: UserDefaults

    // MARK: - Init

    private init() {
        self.defaults = .standard
        if let loaded = Self.loadFrom(.standard) { channels = loaded }
    }

    /// Test-only: a unique `suiteName` isolates the store.
    init(suiteName: String) {
        self.defaults = UserDefaults(suiteName: suiteName) ?? .standard
        if let loaded = Self.loadFrom(self.defaults) { channels = loaded }
    }

    // MARK: - Public API

    public func isFollowing(_ channelId: String) -> Bool {
        channels[channelId] != nil
    }

    /// Returns all followed channels sorted alphabetically by title.
    public func allChannels() -> [LocalChannel] {
        channels.values.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    public func allChannelsSortedBySubscriptionDate() -> [LocalChannel] {
        channels.values.sorted { $0.addedAt > $1.addedAt }
    }

    /// Follows a channel. Idempotent — following the same ID again is a no-op.
    public func follow(_ channel: LocalChannel) {
        follow([channel])
    }

    /// Saves once; channels that are followed already stay as they are.
    public func follow(_ newChannels: [LocalChannel]) {
        let added = newChannels.filter { channels[$0.id] == nil }
        guard !added.isEmpty else { return }
        for channel in added { channels[channel.id] = channel }
        persist()
        for channel in added { postChange(channelId: channel.id, followed: true) }
    }

    /// Unfollows a channel by ID. No-op if the channel is not currently followed.
    public func unfollow(channelId: String) {
        guard channels.removeValue(forKey: channelId) != nil else { return }
        persist()
        postChange(channelId: channelId, followed: false)
    }

    private func postChange(channelId: String, followed: Bool) {
        NotificationCenter.default.post(
            name: .localSubscriptionsDidChange, object: self, userInfo: ["channelId": channelId, "followed": followed])
    }

    /// A channel's name and thumbnail as an RSS refresh found them.
    public struct MetadataUpdate: Sendable {
        public let channelId: String
        public let title: String?
        public let thumbnailURL: URL?

        public init(channelId: String, title: String?, thumbnailURL: URL?) {
            self.channelId = channelId
            self.title = title
            self.thumbnailURL = thumbnailURL
        }
    }

    /// Updates the stored name and/or thumbnail for an already-followed channel.
    /// No-op if the channel is not currently followed.
    public func updateMetadata(channelId: String, title: String?, thumbnailURL: URL?) {
        updateMetadata([MetadataUpdate(channelId: channelId, title: title, thumbnailURL: thumbnailURL)])
    }

    /// Updates the stored names and thumbnails of followed channels after an RSS refresh, so
    /// metadata stays fresh without a separate API call. Saves once, and not at all when
    /// nothing changed; channels not followed are skipped.
    public func updateMetadata(_ updates: [MetadataUpdate]) {
        var changed = false
        for update in updates {
            guard var channel = channels[update.channelId] else { continue }
            if let title = update.title, !title.isEmpty { channel.title = title }
            if let thumbnailURL = update.thumbnailURL { channel.thumbnailURL = thumbnailURL }
            if channel != channels[update.channelId] {
                channels[update.channelId] = channel
                changed = true
            }
        }
        if changed { persist() }
    }

    // MARK: - UserDefaultsBackedStore

    func encodedValue() -> [String: LocalChannel] { channels }
}
