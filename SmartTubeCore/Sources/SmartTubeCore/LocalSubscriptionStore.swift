import Foundation

// MARK: - LocalSubscriptionStore
//
// Persists locally followed channels on-device in UserDefaults as JSON.
// No authentication required — mirrors the VideoStateStore pattern exactly.
// Thread-safe: implemented as a Swift actor.
//
// Subscriptions are stored as a [channelId: LocalChannel] dictionary.
// On each RSS refresh, metadata (title, thumbnail) is updated via updateMetadata(_:), in one save.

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

    /// Designated initializer for unit testing.
    /// Pass a unique `suiteName` string to get a fully isolated store with no
    /// shared UserDefaults state — mirrors VideoStateStore(suiteName:).
    init(suiteName: String) {
        self.defaults = UserDefaults(suiteName: suiteName) ?? .standard
        if let loaded = Self.loadFrom(self.defaults) { channels = loaded }
    }

    // MARK: - Public API

    /// Returns true if the channel with `channelId` is currently followed.
    public func isFollowing(_ channelId: String) -> Bool {
        channels[channelId] != nil
    }

    /// Returns all followed channels sorted alphabetically by title.
    public func allChannels() -> [LocalChannel] {
        channels.values.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    /// Returns all followed channels sorted by subscription date, newest-first.
    public func allChannelsSortedBySubscriptionDate() -> [LocalChannel] {
        channels.values.sorted { $0.addedAt > $1.addedAt }
    }

    /// Follows a channel. Idempotent — following the same ID again is a no-op.
    public func follow(_ channel: LocalChannel) {
        guard channels[channel.id] == nil else { return }
        channels[channel.id] = channel
        persist()
    }

    /// Unfollows a channel by ID. No-op if the channel is not currently followed.
    public func unfollow(channelId: String) {
        channels.removeValue(forKey: channelId)
        persist()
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
