import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - AIChannelStoreTests
//
// Hide AI Channels: the list is downloaded once a day and kept, a video without a channel ID is
// looked up once per channel, and nothing is requested while the setting is off.

/// The list's files and YouTube's oEmbed answers, and what was asked for.
private actor Server {
    var lists: [AIChannelStore.List: String]
    private(set) var downloads = 0
    private(set) var lookups: [String] = []
    private let authorURLs: [String: String]

    init(lists: [AIChannelStore.List: String] = Server.lists, authorURLs: [String: String] = [:]) {
        self.lists = lists
        self.authorURLs = authorURLs
    }

    static let lists: [AIChannelStore.List: String] = [
        .ids: "! Title: AiSList\n!\nUCslop\nUCnoHandle\n",
        .handles: "! Title: AiSList\n@Slop-Shop\n@%E0%A4%95%E0%A4%B9\n",
    ]

    func setLists(_ lists: [AIChannelStore.List: String]) { self.lists = lists }

    func download(_ list: AIChannelStore.List) -> String? {
        downloads += 1
        return lists[list]
    }

    func answer(_ videoId: String) -> Data? {
        lookups.append(videoId)
        return authorURLs[videoId].map { Data(#"{"title":"t","author_name":"n","author_url":"\#($0)"}"#.utf8) }
    }
}

@Suite("AI channels")
@MainActor
struct AIChannelStoreTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "AIChannelStoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func store(_ server: Server) -> AIChannelStore {
        AIChannelStore(
            folder: folder, download: { await server.download($0) }, answer: { await server.answer($0) })
    }

    /// The fake answers at once, so yielding lets every queued task finish.
    private func settle(until condition: () -> Bool) async {
        for _ in 0..<10_000 where !condition() { await Task.yield() }
    }

    private func video(_ id: String, channel: String, channelId: String? = nil) -> Video {
        Video(id: id, title: id, channelTitle: channel, channelId: channelId)
    }

    private func shown(_ videos: [Video], _ store: AIChannelStore) -> [String] {
        FeedFilter(aiChannels: store.matches).apply(videos).map(\.id)
    }

    @Test("Listed channels are hidden while the setting is on")
    func hidesListedChannels() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = store(Server())
        let videos = [
            video("a", channel: "Slop", channelId: "UCslop"), video("b", channel: "Fine", channelId: "UCfine"),
        ]
        #expect(shown(videos, store) == ["a", "b"])

        store.setOn(true)
        await settle { !store.matches.isEmpty }
        #expect(shown(videos, store) == ["b"])
        // Settings counts each channel once, not its @handle too.
        #expect(store.channelCount == 2)

        store.setOn(false)
        #expect(shown(videos, store) == ["a", "b"])
        #expect(store.channelCount == nil)
    }

    @Test("While the setting is off nothing is requested")
    func offRequestsNothing() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = Server()
        #expect(await store(server).lookUp([video("a", channel: "Slop")]).isEmpty)
        #expect(await server.downloads == 0)
        #expect(await server.lookups.isEmpty)
    }

    @Test("A video without a channel ID is looked up, once per channel, also after a relaunch")
    func looksUpChannels() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = Server(authorURLs: [
            "a": "https://www.youtube.com/@slop-shop",
            "b": "https://www.youtube.com/@%E0%A4%95%E0%A4%B9",
            "c": "https://www.youtube.com/channel/UCnoHandle",
            "d": "https://www.youtube.com/@Fine",
        ])
        let videos = [
            video("a", channel: "Slop"), video("a2", channel: "Slop"), video("b", channel: "Hindi"),
            video("c", channel: "No Handle"), video("d", channel: "Fine"), video("e", channel: "Not embeddable"),
            video("f", channel: "Known", channelId: "UCfine"),
        ]
        let first = store(server)
        first.setOn(true)
        await settle { !first.matches.isEmpty }
        let matches = await first.lookUp(videos)
        #expect(matches == first.matches)
        #expect(shown(videos, first) == ["d", "e", "f"])
        #expect(await server.lookups.sorted() == ["a", "b", "c", "d", "e"])

        let second = store(server)
        second.setOn(true)
        _ = await second.lookUp(videos)
        #expect(shown(videos, second) == ["d", "e", "f"])
        #expect(await server.lookups.sorted() == ["a", "b", "c", "d", "e", "e"])
        #expect(await server.downloads == 2)
    }

    @Test("A listed channel the viewer subscribes to stays visible, with and without its ID, until they leave it")
    func sparesOwnChannels() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = store(Server(authorURLs: ["b": "https://www.youtube.com/@slop-shop"]))
        let videos = [
            video("a", channel: "Slop", channelId: "UCslop"), video("b", channel: "Slop"),
            video("c", channel: "No Handle", channelId: "UCnoHandle"),
        ]
        store.ownChannels = ["UCslop": "Slop"]
        store.setOn(true)
        await settle { !store.matches.isEmpty }
        _ = await store.lookUp(videos)
        #expect(shown(videos, store) == ["a", "b"])

        store.ownChannels = [:]
        #expect(shown(videos, store).isEmpty)
        store.ownChannels = ["UCnoHandle": "No Handle"]
        #expect(shown(videos, store) == ["c"])
    }

    @Test("A day later the list is downloaded again; a failed download keeps the saved one")
    func refreshes() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = Server()
        let file = folder.appending(path: "ai-channels.txt")
        try "UCold".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -25 * 3600)], ofItemAtPath: file.path)

        // Only one of the two files is there.
        await server.setLists([.ids: "UCslop"])
        let failing = store(server)
        failing.setOn(true)
        #expect(await failing.lookUp([]) == ["UCold"])
        await settle { !failing.isDownloading }
        #expect(await server.downloads == 2)
        #expect(failing.matches == ["UCold"])
        #expect(failing.lastDownload.map { Date().timeIntervalSince($0) > 24 * 3600 } == true)
        #expect(try String(contentsOf: file, encoding: .utf8) == "UCold")

        await server.setLists(Server.lists)
        let store = store(server)
        store.setOn(true)
        await settle { store.matches.contains("UCslop") }
        #expect(store.matches == ["UCslop", "UCnoHandle", "@slop-shop", "@कह"])
        #expect(store.lastDownload.map { Date().timeIntervalSince($0) < 3600 } == true)
    }
}
