import Foundation

/// What the updater needs from the sideloading tool that installed the app.
public protocol UpdateServer: Sendable {
    var baseURL: URL { get }
    /// The server's record of the running app. `tvAddress` is this Apple TV's IP address, which
    /// tells apart several Apple TVs.
    func installedApp(bundleID: String, tvAddress: String?) async throws -> ATVLoadlyClient.App
    func follow(_ channel: UpdateChannel, app: ATVLoadlyClient.App) async throws
    func startUpdate(of app: ATVLoadlyClient.App, to update: AppUpdate, channel: UpdateChannel) async throws
    func isInstalling(_ app: ATVLoadlyClient.App) async throws -> Bool
}

/// Talks to atvloadly (https://github.com/bitxeno/atvloadly), a service on the user's own network
/// that signs apps and installs them on the Apple TV.
public struct ATVLoadlyClient: UpdateServer {
    public struct App: Decodable, Equatable, Sendable {
        struct Source: Decodable, Equatable, Sendable {
            let kind: String
            let url: String
            let filter: String
            let prerelease: Bool
            let autoUpdate: Bool
            let failedBuildID: String
            let error: String

            private enum CodingKeys: String, CodingKey {
                case kind, url, filter, prerelease
                case autoUpdate = "auto_update"
                case failedBuildID = "failed_build_id"
                case error = "check_error"
            }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                kind = try values.decodeIfPresent(String.self, forKey: .kind) ?? ""
                url = try values.decodeIfPresent(String.self, forKey: .url) ?? ""
                filter = try values.decodeIfPresent(String.self, forKey: .filter) ?? ""
                prerelease = try values.decodeIfPresent(Bool.self, forKey: .prerelease) ?? false
                autoUpdate = try values.decodeIfPresent(Bool.self, forKey: .autoUpdate) ?? false
                failedBuildID = try values.decodeIfPresent(String.self, forKey: .failedBuildID) ?? ""
                error = try values.decodeIfPresent(String.self, forKey: .error) ?? ""
            }
        }
        let id: Int
        let udid: String
        let bundleIDs: [String]
        let source: Source?

        private enum CodingKeys: String, CodingKey {
            case id = "ID"
            case udid, source
            case bundle = "bundle_identifier"
            case custom = "custom_identifier"
            case signed = "signed_bundle_identifier"
        }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(Int.self, forKey: .id)
            udid = try values.decodeIfPresent(String.self, forKey: .udid) ?? ""
            source = try values.decodeIfPresent(Source.self, forKey: .source)
            bundleIDs = try [.bundle, .custom, .signed]
                .compactMap { try values.decodeIfPresent(String.self, forKey: $0) }
                .filter { !$0.isEmpty }
        }

        /// Signing with an Apple ID appends the team to the bundle ID.
        func isApp(bundleID: String) -> Bool {
            bundleIDs.contains { bundleID == $0 || bundleID.hasPrefix($0 + ".") }
        }

        /// Why it couldn't install `update`, if it tried and failed.
        public func failure(of update: AppUpdate) -> String? {
            guard let source, source.failedBuildID == update.buildID, !source.error.isEmpty else { return nil }
            return source.error
        }
    }

    public enum Failure: Error, Equatable {
        /// SmartTube isn't among the apps it installed.
        case notInstalledByIt
        /// It installed SmartTube on several Apple TVs, and which one this is can't be told.
        case severalTVs
        /// It already follows another source for SmartTube, which is the user's choice.
        case followsOtherSource(String)
        /// It is too old to update apps from GitHub.
        case outdated
        case refused(String)
    }

    static let defaultPort = 5533
    /// Selects the .ipa among a release's files.
    static let assetFilter = #"(?i)^SmartTube-[0-9.]+(-beta\.[0-9]+)?\.ipa$"#

    public let baseURL: URL
    private let session: URLSession

    public init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    // MARK: - Finding it

    /// The server's address from what the user typed: "192.168.1.5", "nas:8080", a full URL.
    public static func address(from text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isURL = text.contains("://")
        guard var parts = URLComponents(string: isURL ? text : "http://\(text)"),
            let host = parts.host, !host.isEmpty, !host.hasSuffix(".")
        else { return nil }
        if !isURL, parts.port == nil { parts.port = defaultPort }
        parts.path = ""
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    /// "192.168.1." for "192.168.1.20".
    public static func subnetPrefix(of address: String) -> String? {
        let parts = address.split(separator: ".")
        return parts.count == 4 ? parts.prefix(3).joined(separator: ".") + "." : nil
    }

    /// Every address on the Apple TV's network where atvloadly could be.
    public static func candidates(near tvAddress: String) -> [URL] {
        guard let prefix = subnetPrefix(of: tvAddress) else { return [] }
        return (1...254).compactMap { address(from: "\(prefix)\($0)") }
    }

    /// The first of `addresses` where atvloadly answers.
    public static func find(among addresses: [URL], session: URLSession = .shared) async -> ATVLoadlyClient? {
        await withTaskGroup(of: ATVLoadlyClient?.self) { group in
            for address in addresses {
                group.addTask {
                    let client = ATVLoadlyClient(baseURL: address, session: session)
                    return await (try? client.apps()) == nil ? nil : client
                }
            }
            for await case let client? in group {
                group.cancelAll()
                return client
            }
            return nil
        }
    }

    // MARK: - Updating

    public func installedApp(bundleID: String, tvAddress: String?) async throws -> App {
        let matches = try await apps().filter { $0.isApp(bundleID: bundleID) }
        if matches.count > 1 {
            let udid = try await devices().first { $0.ip == tvAddress }?.udid
            let here = matches.filter { $0.udid == udid }
            guard here.count == 1 else { throw Failure.severalTVs }
            return here[0]
        }
        guard let app = matches.first else { throw Failure.notInstalledByIt }
        return app
    }

    /// Has it follow SmartTube's releases on `channel`, for this update and for its own automatic
    /// updates, which stay as the user set them.
    public func follow(_ channel: UpdateChannel, app: App) async throws {
        struct Source: Encodable {
            let kind = "github"
            let url = ProjectLinks.repository
            let filter = ATVLoadlyClient.assetFilter
            let prerelease: Bool
            let autoUpdate: Bool

            private enum CodingKeys: String, CodingKey {
                case kind, url, filter, prerelease
                case autoUpdate = "auto_update"
            }
        }
        let prerelease = channel == .beta
        if let source = app.source, !source.kind.isEmpty {
            guard source.kind == "github",
                source.url.caseInsensitiveCompare(ProjectLinks.repository) == .orderedSame
            else { throw Failure.followsOtherSource(source.url) }
            if source.prerelease == prerelease, source.filter == Self.assetFilter { return }
        }
        let source = Source(prerelease: prerelease, autoUpdate: app.source?.autoUpdate ?? false)
        try await post("api/apps/\(app.id)/source", body: JSONEncoder().encode(source))
    }

    /// Names the build, because atvloadly would otherwise take the first release in GitHub's list,
    /// which isn't sorted by version.
    public func startUpdate(of app: App, to update: AppUpdate, channel: UpdateChannel) async throws {
        try await follow(channel, app: app)
        try await post("api/apps/\(app.id)/source/update", body: JSONEncoder().encode(["build_id": update.buildID]))
    }

    public func isInstalling(_ app: App) async throws -> Bool {
        let installing: [App] = try await get("api/apps/installing")
        return installing.contains { $0.id == app.id }
    }

    // MARK: - Requests

    private struct Device: Decodable {
        let ip: String
        let udid: String
    }

    private struct Reply<Content: Decodable>: Decodable {
        let code: Int
        let msg: String
        let data: Content?
    }

    private struct Ignored: Decodable {
        init(from decoder: Decoder) {}
    }

    func apps() async throws -> [App] { try await get("api/apps") }

    private func devices() async throws -> [Device] { try await get("api/devices") }

    /// Short timeout: also used to probe every address of the network.
    private func get<Content: Decodable>(_ path: String) async throws -> Content {
        let request = URLRequest(
            url: baseURL.appending(path: path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        guard let content: Content = try await send(request) else { throw URLError(.cannotParseResponse) }
        return content
    }

    /// Long timeout: atvloadly asks GitHub before it answers.
    private func post(_ path: String, body: Data) async throws {
        var request = URLRequest(url: baseURL.appending(path: path), timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let _: Ignored? = try await send(request)
    }

    private func send<Content: Decodable>(_ request: URLRequest) async throws -> Content? {
        let (data, response) = try await session.data(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode, status == 404 || status == 405 {
            throw Failure.outdated
        }
        let reply = try JSONDecoder().decode(Reply<Content>.self, from: data)
        guard reply.code == 200 else { throw Failure.refused(reply.msg) }
        return reply.data
    }
}
