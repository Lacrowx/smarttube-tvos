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

    private enum CodingKeys: String, CodingKey {
        case id, title, thumbnailURL, addedAt
    }

    /// Only the ID is required: a key another release doesn't write gets its default, so a
    /// followed channel isn't lost.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        thumbnailURL = try c.decodeIfPresent(URL.self, forKey: .thumbnailURL)
        addedAt = try c.decodeIfPresent(Date.self, forKey: .addedAt) ?? .distantPast
    }
}

// MARK: - Channel conversion

extension LocalChannel {
    public func toChannel() -> Channel {
        Channel(id: id, title: title, thumbnailURL: thumbnailURL, isSubscribed: true)
    }
}
