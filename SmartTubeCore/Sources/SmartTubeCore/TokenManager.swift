import Foundation
import os

private let keychainLog = Logger(subsystem: appSubsystem, category: "Keychain")

// MARK: - TokenManager
//
// Actor that owns all Keychain storage for OAuth tokens.
//
// AuthService creates and holds a TokenManager, reading initial token state
// via `initialSnapshot` (nonisolated — safe from synchronous init).
// Consumers that want to react to future token changes subscribe to `updates`.
//
// Conservative scope (task #62): AuthService delegates Keychain I/O here but
// still maintains its own @Observable stored vars for UI binding. The
// AsyncStream is available for future consumer migration but not yet consumed
// by InnerTubeAPI / VideoPreloadCache.

public actor TokenManager {

    // MARK: - Types

    public enum Update: Sendable {
        case refreshed(token: String?, expiresAt: Date?)
        case signedOut
    }

    public struct Snapshot: Sendable {
        public let accessToken: String?
        public let refreshToken: String?
        public let tokenExpiry: Date?
        public let accountName: String?
        public let accountAvatarURL: URL?
        /// Selected Brand Account (nil = primary account).
        public let pageId: String?
        /// The OAuth client that issued the refresh token; nil for sign-ins stored before it was kept.
        public let clientCredentials: YouTubeClientCredentials?
    }

    // MARK: - State

    private var accessToken: String?
    private var refreshToken: String?
    private var tokenExpiry: Date?
    private var accountName: String?
    private var accountAvatarURL: URL?

    private let service: String
    /// Where the items are kept (`KeychainAccessGroup`); nil leaves it to the keychain.
    private let accessGroup: String?

    // MARK: - Stream

    private var continuation: AsyncStream<Update>.Continuation?

    /// Subscribe to receive future token updates without polling AuthService.
    /// `nonisolated let` — accessible without `await`, safe cross-actor.
    nonisolated public let updates: AsyncStream<Update>

    // MARK: - Initial snapshot

    /// Snapshot of Keychain values at init time.
    /// `nonisolated let` — AuthService.init() reads this without `await`.
    nonisolated public let initialSnapshot: Snapshot

    // MARK: - Init

    public init(keychainService: String = "com.smarttube.auth") {
        self.init(keychainService: keychainService, accessGroup: KeychainAccessGroup.current)
    }

    init(keychainService: String, accessGroup: String?) {
        service = keychainService
        self.accessGroup = accessGroup
        let read = { (key: String) in Self.kcRead(service: keychainService, key: key, group: accessGroup) }

        var cont: AsyncStream<Update>.Continuation!
        let stream = AsyncStream<Update> { cont = $0 }
        updates = stream
        continuation = cont

        let snap = Snapshot(
            accessToken: read("st_access_token"),
            refreshToken: read("st_refresh_token"),
            tokenExpiry: {
                guard let stored = read("st_token_expiry")
                else { return nil }
                return ISO8601DateFormatter().date(from: stored)
            }(),
            accountName: read("st_account_name"),
            accountAvatarURL: read("st_avatar_url")
                .flatMap(URL.init(string:)),
            pageId: read("st_page_id"),
            clientCredentials: {
                guard let id = read("st_client_id"), let secret = read("st_client_secret") else { return nil }
                return YouTubeClientCredentials(clientId: id, clientSecret: secret)
            }()
        )
        initialSnapshot = snap
        accessToken = snap.accessToken
        refreshToken = snap.refreshToken
        tokenExpiry = snap.tokenExpiry
        accountName = snap.accountName
        accountAvatarURL = snap.accountAvatarURL
    }

    // MARK: - Reads

    public func isSignedIn() -> Bool { accessToken != nil }

    // MARK: - Mutations

    public func setToken(
        access: String?,
        refresh: String?,
        expiry: Date?,
        accountName: String?,
        avatarURL: URL?
    ) {
        self.accessToken = access
        self.refreshToken = refresh
        self.tokenExpiry = expiry
        self.accountName = accountName
        self.accountAvatarURL = avatarURL
        persistToKeychain()
        continuation?.yield(.refreshed(token: access, expiresAt: expiry))
    }

    public func setPageId(_ value: String?) {
        Self.kcSet(service: service, group: accessGroup, key: "st_page_id", value: value)
    }

    /// Keeps the OAuth client that issued the token, so refreshes use the same one.
    public func setClientCredentials(_ creds: YouTubeClientCredentials) {
        Self.kcSet(service: service, group: accessGroup, key: "st_client_id", value: creds.clientId)
        Self.kcSet(service: service, group: accessGroup, key: "st_client_secret", value: creds.clientSecret)
    }

    /// Forgets the kept OAuth client, after the token endpoint rejected it.
    public func clearClientCredentials() {
        Self.kcSet(service: service, group: accessGroup, key: "st_client_id", value: nil)
        Self.kcSet(service: service, group: accessGroup, key: "st_client_secret", value: nil)
    }

    public func clearToken() {
        accessToken = nil
        refreshToken = nil
        tokenExpiry = nil
        accountName = nil
        accountAvatarURL = nil
        deleteFromKeychain()
        continuation?.yield(.signedOut)
    }

    // MARK: - Private Keychain I/O

    private func persistToKeychain() {
        let fmt = ISO8601DateFormatter()
        Self.kcSet(service: service, group: accessGroup, key: "st_access_token", value: accessToken)
        Self.kcSet(service: service, group: accessGroup, key: "st_refresh_token", value: refreshToken)
        Self.kcSet(
            service: service, group: accessGroup, key: "st_token_expiry",
            value: tokenExpiry.map { fmt.string(from: $0) })
        Self.kcSet(service: service, group: accessGroup, key: "st_account_name", value: accountName)
        Self.kcSet(service: service, group: accessGroup, key: "st_avatar_url", value: accountAvatarURL?.absoluteString)
    }

    private func deleteFromKeychain() {
        for key in [
            "st_access_token", "st_refresh_token", "st_token_expiry",
            "st_account_name", "st_avatar_url", "st_page_id", "st_client_id", "st_client_secret",
        ] {
            Self.kcDelete(service: service, key: key)
        }
    }

    // MARK: - Static (nonisolated) Keychain helpers
    // Static methods are nonisolated — safe to call from actor init.

    /// Reads `key` from `group`. An item still kept elsewhere (saved by an earlier build, or by
    /// one signed differently) is read from wherever this app can see it and moved into `group`.
    private static func kcRead(service: String, key: String, group: String?) -> String? {
        if let group, let value = kcGet(service: service, key: key, group: group) { return value }
        guard let value = kcGet(service: service, key: key, group: nil) else { return nil }
        if group != nil { kcSet(service: service, group: group, key: key, value: value) }
        return value
    }

    private static func kcGet(service: String, key: String, group: String?) -> String? {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        if let group { query[kSecAttrAccessGroup] = group }
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Writes `value` for `key` into `group`, updating the item in place or adding it, so a
    /// failed write never loses the value already stored. Copies kept in other groups are
    /// removed only after the write succeeded. `nil` deletes the key everywhere.
    private static func kcSet(service: String, group: String?, key: String, value: String?) {
        guard let value, let data = value.data(using: .utf8) else {
            kcDelete(service: service, key: key)
            return
        }
        let item: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
        ]
        let attributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
        ]
        var status = kcUpdateOrAdd(item, group: group, attributes: attributes)
        if status == errSecSuccess, let group {
            kcDeleteCopies(of: item, outside: group)
        } else if status != errSecSuccess, group != nil {
            // A signature that doesn't allow `group` keeps the item where the keychain puts it.
            status = kcUpdateOrAdd(item, group: nil, attributes: attributes)
        }
        if status != errSecSuccess {
            keychainLog.error("keychain write of \(key, privacy: .public) failed: OSStatus \(status, privacy: .public)")
        }
    }

    /// Updates `item` in `group` (wherever it is when nil), or adds it there when missing.
    private static func kcUpdateOrAdd(
        _ item: [CFString: Any], group: String?, attributes: [CFString: Any]
    ) -> OSStatus {
        var query = item
        if let group { query[kSecAttrAccessGroup] = group }
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        guard status == errSecItemNotFound else { return status }
        return SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
    }

    /// Deletes copies of `item` kept in groups other than `group` (saved by an earlier build,
    /// or by one signed differently).
    private static func kcDeleteCopies(of item: [CFString: Any], outside group: String) {
        var query = item
        query[kSecMatchLimit] = kSecMatchLimitAll
        query[kSecReturnAttributes] = true
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let copies = result as? [[String: Any]]
        else { return }
        for copy in copies {
            guard let other = copy[kSecAttrAccessGroup as String] as? String, other != group else { continue }
            var delete = item
            delete[kSecAttrAccessGroup] = other
            SecItemDelete(delete as CFDictionary)
        }
    }

    private static func kcDelete(service: String, key: String) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
