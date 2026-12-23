import Foundation
import Security
import os

private let topShelfLog = Logger(subsystem: appSubsystem, category: "TopShelf")

// MARK: - TopShelfSnapshot
//
// What the Top Shelf shows above the app on the Apple TV's Home Screen: saved by the app, shown by
// its Top Shelf extension. The keychain is what the two share, not an app group: atvloadly loses the
// group when it signs the app, or refuses an app that asks for one its profile doesn't have.

public struct TopShelfSnapshot: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public let videoID: String
        public let title: String
        public let channel: String
        /// Nil for a live video, which has no age.
        public let publishedAt: Date?
        public let imageURL: URL?
        /// 0.0 – 1.0
        public let watchProgress: Double?

        /// "Title · Channel · 2 hours ago", in the one line the Top Shelf has for a video. The age is
        /// of now: the snapshot can be days old.
        public func label(locale: Locale, now: Date = Date()) -> String {
            [title, channel, publishedAt.flatMap { VideoAge.label(publishedAt: $0, now: now, locale: locale) } ?? ""]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
        }
    }

    public struct Row: Codable, Equatable, Sendable {
        public let title: String?
        public let items: [Item]
    }

    /// More than this is a long way to scroll above the Home Screen.
    public static let videosPerRow = 12

    public let rows: [Row]
    /// The app's language: the extension has no translations, so its own locale is always English.
    public let localeIdentifier: String

    public init(
        _ rows: [TopShelfRow], locale: Locale = .current, rowTitle: (HomeRowSource) -> String,
        videoTitle: (Video) -> String
    ) {
        localeIdentifier = locale.identifier
        self.rows = rows.map { row in
            Row(
                title: row.source.map(rowTitle),
                items: row.videos.prefix(Self.videosPerRow).map { video in
                    Item(
                        videoID: video.id, title: videoTitle(video), channel: video.channelTitle,
                        publishedAt: video.isLive ? nil : video.publishedAt,
                        imageURL: video.thumbnailURL ?? video.mqThumbnailURL, watchProgress: video.watchProgress)
                })
        }
    }

    // MARK: Keychain

    public static let keychainService = "com.smarttube.topshelf"

    /// No access group: a new item then goes to the first group of the app's signature, and reading
    /// looks in all of the extension's. That is the profile's group when atvloadly signed both, and
    /// the app's own, which the extension's entitlements name, when Xcode did.
    private static func query(_ service: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "snapshot"]
    }

    public static func load(service: String = keychainService) -> TopShelfSnapshot? {
        var result: AnyObject?
        let query = query(service).merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data
        else { return nil }
        return try? JSONDecoder().decode(TopShelfSnapshot.self, from: data)
    }

    public func save(service: String = keychainService) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        // Not updated in place: one saved by a build signed differently is in another group.
        SecItemDelete(Self.query(service) as CFDictionary)
        let item = Self.query(service).merging([
            kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
        ]) { $1 }
        let status = SecItemAdd(item as CFDictionary, nil)
        if status != errSecSuccess {
            topShelfLog.error("saving the Top Shelf failed: OSStatus \(status, privacy: .public)")
        }
    }
}
