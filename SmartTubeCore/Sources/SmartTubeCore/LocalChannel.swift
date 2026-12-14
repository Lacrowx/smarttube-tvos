import Foundation

// MARK: - LocalChannel
//
// Stored by LocalSubscriptionStore as JSON in UserDefaults. Only a record of intent; title and thumbnail
// are refreshed from RSS.

public struct LocalChannel: Codable, Hashable, Sendable, Identifiable {
    public let id: String  // YouTube channel ID, e.g. "UCBcRF18a7Qf58cCRy5xuWwQ"
    public var title: String
    public var thumbnailURL: URL?
    public var addedAt: Date

    public init(id: String, title: String, thumbnailURL: URL? = nil) {
        self.id = id
        self.title = title
        self.thumbnailURL = thumbnailURL
        self.addedAt = Date()
    }
}

// MARK: - Channel conversion

extension LocalChannel {
    public func toChannel() -> Channel {
        Channel(id: id, title: title, thumbnailURL: thumbnailURL, isSubscribed: true)
    }
}
