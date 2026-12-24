import Foundation
import Observation
import os

private let aiChannelLog = Logger(subsystem: appSubsystem, category: "AIChannels")

// MARK: - AIChannelStore
//
// The channels on AiSList's blocklist (https://github.com/Override92/AiSList), a community list of
// channels that publish AI-generated videos, for Settings › Feeds › Hide AI Channels. The
// list's licence (CC BY-NC 4.0) doesn't fit the app's, so it is downloaded and never part of the app.

@MainActor
@Observable
public final class AIChannelStore {
    public static let shared = AIChannelStore(
        folder: .cachesDirectory, download: downloadedList,
        answer: { await OEmbed.shared.answer(videoId: $0, timeout: 3) })

    /// The list has channel IDs and @handles in a file each.
    enum List: String, Sendable {
        case ids = "aislist_blocklist_channelids.txt"
        case handles = "aislist_blocklist.txt"
    }

    /// `lookUp`, as the view models take it.
    public typealias LookUp = @MainActor ([Video]) async -> Set<String>

    static let refreshAfter: TimeInterval = 24 * 3600

    /// A download of the list.
    struct Copy: Sendable {
        /// Channel IDs and lowercase @handles, mostly of the same channels.
        let entries: Set<String>
        let channelCount: Int
        let downloaded: Date

        init(entries: Set<String>, downloaded: Date) {
            self.entries = entries
            channelCount = entries.count { $0.hasPrefix("UC") }
            self.downloaded = downloaded
        }
    }

    /// What `FeedFilter.aiChannels` matches; empty while the setting is off.
    public private(set) var matches: Set<String> = []
    /// The channels the viewer subscribes to or follows, channel ID → name: they stay visible.
    public var ownChannels: [String: String] = [:] {
        didSet { if ownChannels != oldValue, let list { show(list) } }
    }
    /// nil while the setting is off, and until the first download is there.
    private var list: Copy?
    public private(set) var isDownloading = false
    public var channelCount: Int? { list?.channelCount }
    public var lastDownload: Date? { list?.downloaded }

    /// The channels of videos without a channel ID, as `Copy.entries` has them, by the channel's name.
    @ObservationIgnored private var accounts: [String: String] = [:]
    @ObservationIgnored private var isOn = false
    @ObservationIgnored private var reading: Task<Void, Never>?

    private let listFile: URL
    private let accountsFile: URL
    private let download: @Sendable (List) async -> String?
    private let answer: @Sendable (_ videoId: String) async -> Data?

    /// - Parameter answer: YouTube's oEmbed answer for a video.
    init(
        folder: URL, download: @escaping @Sendable (List) async -> String?,
        answer: @escaping @Sendable (_ videoId: String) async -> Data?
    ) {
        listFile = folder.appending(path: "ai-channels.txt")
        accountsFile = folder.appending(path: "ai-channel-accounts.json")
        self.download = download
        self.answer = answer
    }

    public func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        guard on else {
            list = nil
            matches = []
            return
        }
        reading = Task {
            let saved = await Task.detached { [listFile] in Self.savedCopy(listFile) }.value
            accounts =
                (try? Data(contentsOf: accountsFile))
                .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
            if let saved { show(saved) }
            refreshIfStale()
        }
    }

    /// Finds out the channels of the videos that don't tell their channel's ID (the signed-in Home's,
    /// and videos by several channels, where the uploader counts), one request per channel name, and
    /// returns the `matches` that hide them. A channel that can't be looked up stays visible.
    public func lookUp(_ videos: [Video]) async -> Set<String> {
        guard isOn else { return [] }
        await reading?.value
        refreshIfStale()
        let unknown = Dictionary(
            videos.filter { $0.channelId == nil && !$0.channelTitle.isEmpty && accounts[$0.channelTitle] == nil }
                .map { ($0.channelTitle, $0.id) },
            uniquingKeysWith: { first, _ in first })
        guard !unknown.isEmpty else { return matches }
        let answer = self.answer
        let found = await withTaskGroup(of: (String, String?).self) { group in
            for (name, videoId) in unknown {
                group.addTask { (name, await answer(videoId).flatMap(Self.account)) }
            }
            var found: [String: String] = [:]
            for await (name, account) in group { found[name] = account }
            return found
        }
        aiChannelLog.notice("looked up \(unknown.count) channels, found \(found.count)")
        guard !found.isEmpty else { return matches }
        accounts.merge(found) { _, new in new }
        try? JSONEncoder().encode(accounts).write(to: accountsFile, options: .atomic)
        if let list, found.values.contains(where: list.entries.contains) { show(list) }
        return matches
    }

    private func show(_ copy: Copy) {
        guard isOn else { return }
        list = copy
        let names = accounts.filter { copy.entries.contains($0.value) }.keys
        matches = copy.entries.union(names.map(Video.matchWithoutChannelID))
            .subtracting(ownChannels.keys)
            .subtracting(ownChannels.values.map(Video.matchWithoutChannelID))
    }

    // MARK: - The list

    private func refreshIfStale() {
        guard isOn, !isDownloading, Date().timeIntervalSince(lastDownload ?? .distantPast) > Self.refreshAfter
        else { return }
        isDownloading = true
        Task {
            defer { isDownloading = false }
            guard let copy = await Self.newCopy(download, savedTo: listFile) else {
                aiChannelLog.error("the list didn't download; the saved one stays")
                return
            }
            aiChannelLog.notice("new list: \(copy.channelCount) channels")
            show(copy)
        }
    }

    /// nil unless both files are there: the feeds need the IDs, `lookUp` mostly the @handles.
    nonisolated private static func newCopy(
        _ download: @Sendable (List) async -> String?, savedTo file: URL
    ) async -> Copy? {
        async let idLines = download(.ids)
        async let handleLines = download(.handles)
        guard let ids = await idLines.map(entries), let handles = await handleLines.map(entries),
            !ids.isEmpty, !handles.isEmpty
        else { return nil }
        let entries = ids.union(handles)
        try? entries.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        return Copy(entries: entries, downloaded: Date())
    }

    nonisolated private static func savedCopy(_ file: URL) -> Copy? {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
            let downloaded = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        else { return nil }
        return Copy(entries: entries(in: text), downloaded: downloaded)
    }

    /// The channels in a file of the list, which has comments too.
    nonisolated static func entries(in text: String) -> Set<String> {
        Set(text.split(whereSeparator: \.isNewline).compactMap { entry(String($0)) })
    }

    /// An ID or @handle as `Copy.entries` has it. The list writes some @handles percent-encoded, and in the
    /// channel's own mix of upper and lower case, which YouTube ignores.
    nonisolated private static func entry(_ text: String) -> String? {
        if text.hasPrefix("UC") { return text }
        guard text.hasPrefix("@") else { return nil }
        return (text.removingPercentEncoding ?? text).lowercased()
    }

    nonisolated static func account(fromOEmbed data: Data) -> String? {
        struct Answer: Decodable {
            let channel: URL
            private enum CodingKeys: String, CodingKey { case channel = "author_url" }
        }
        return (try? JSONDecoder().decode(Answer.self, from: data)).flatMap { entry($0.channel.lastPathComponent) }
    }

    @Sendable nonisolated private static func downloadedList(_ list: List) async -> String? {
        let folder = "https://raw.githubusercontent.com/Override92/AiSList/main/AiSList/"
        guard let url = URL(string: folder + list.rawValue),
            let (data, response) = try? await URLSession(configuration: .ephemeral).data(from: url),
            (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
