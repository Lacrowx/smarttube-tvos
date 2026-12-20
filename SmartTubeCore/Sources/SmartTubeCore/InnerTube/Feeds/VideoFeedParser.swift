import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

/// Reads an answer as one flat list of videos: subscriptions, history, search, a channel, a
/// playlist, and the signed-in Home.
struct VideoFeedParser {
    private(set) var videos: [Video] = []
    private(set) var nextPage = NextPage()
    /// History lists its tiles in sections named "Today", "Yesterday", "This week": the closest date
    /// for a tile that names none itself.
    private var sectionDate: Date?

    /// Every known answer reaches its items above this: WEB at about 6, TV Home and history at 8, TV
    /// subscriptions, with a tab per channel, at 13.
    private static let maxDepth = 16

    /// Renderers that only wrap, and where their content is. Going straight to it saves the depth
    /// they would cost: TV answers start with six of them.
    private static let wrappers = [
        ("tvBrowseRenderer", "content"),
        ("tvSecondaryNavRenderer", "sections"),
        ("tvSecondaryNavSectionRenderer", "tabs"),
        ("tabRenderer", "content"),
        ("tvSurfaceContentRenderer", "content"),
        ("sectionListRenderer", "contents"),
    ]

    /// Rows of the page. A continuation inside one pages the row, not the feed.
    private static let shelves = [("shelfRenderer", "content"), ("horizontalListRenderer", "items")]
    private static let webShelves = ["richShelfRenderer", "reelShelfRenderer"]

    /// Opens a panel, whose token would compete with the feed's: a channel's header has its About.
    private static let panelEndpoint = "showEngagementPanelEndpoint"

    private var subtreesBelowLimit = 0

    init(_ answer: JSONNode) {
        read(answer, depth: 0)
        let skipped = subtreesBelowLimit
        if skipped > 0 {
            tubeLog.notice("feed parser: skipped \(skipped, privacy: .public) subtrees deeper than \(Self.maxDepth)")
        }
    }

    private mutating func read(_ node: JSONNode, depth: Int) {
        guard depth < Self.maxDepth else {
            subtreesBelowLimit += 1
            return
        }
        guard node.object != nil else {
            for element in node.list { read(element, depth: depth + 1) }
            return
        }
        nextPage.note(in: node)
        if readContainer(node, depth: depth) || readItem(in: node) || readRichItem(node, depth: depth)
            || node["continuationItemRenderer"].exists
        {
            return
        }
        readValues(of: node, depth: depth)
    }

    private mutating func readValues(of node: JSONNode, depth: Int) {
        for (key, value) in node.object ?? [:] where key != Self.panelEndpoint {
            read(JSONNode(value), depth: depth + 1)
        }
    }

    // MARK: - Containers

    private mutating func readContainer(_ node: JSONNode, depth: Int) -> Bool {
        for (wrapper, content) in Self.wrappers where node[wrapper].object != nil {
            if wrapper == "sectionListRenderer" { nextPage.note(in: node[wrapper]) }
            read(node[wrapper, content], depth: depth + 1)
            return true
        }
        for (shelf, content) in Self.shelves where node[shelf].object != nil {
            readShelf(node[shelf], items: node[shelf, content], depth: depth)
            return true
        }
        if let shelf = Self.webShelves.lazy.map({ node[$0] }).first(where: { $0.object != nil }) {
            readShelf(shelf, items: shelf, depth: depth)
            return true
        }
        guard node["itemSectionRenderer"].object != nil else { return false }
        readSection(node["itemSectionRenderer"], depth: depth)
        return true
    }

    private mutating func readShelf(_ shelf: JSONNode, items: JSONNode, depth: Int) {
        nextPage.enterShelf()
        nextPage.note(in: shelf)
        read(items, depth: depth + 1)
        nextPage.leaveShelf()
    }

    private mutating func readSection(_ section: JSONNode, depth: Int) {
        let outerDate = sectionDate
        if section["header"].object != nil {
            sectionDate = Self.title(ofHeader: section["header"]).flatMap(YouTubeText.sectionDate)
        }
        read(section["contents"], depth: depth + 1)
        sectionDate = outerDate
    }

    private static func title(ofHeader header: JSONNode) -> String? {
        let renderers = [
            "tileGroupHeaderRenderer", "itemSectionHeaderRenderer", "richSectionHeaderRenderer",
            "sectionHeaderRenderer",
        ]
        return renderers.lazy.compactMap { header[$0, "title"].text }.first
    }

    // MARK: - Items

    private mutating func readItem(in node: JSONNode) -> Bool {
        guard let (_, result) = InnerTubeAPI.videoItem(in: node) else { return false }
        if var video = try? result.get() {
            video.publishedAt = video.publishedAt ?? sectionDate
            videos.append(video)
        }
        return true
    }

    private mutating func readRichItem(_ node: JSONNode, depth: Int) -> Bool {
        let content = node["richItemRenderer", "content"]
        guard let keys = content.object?.keys else { return false }
        if readItem(in: content) { return true }
        if let token = NextPage.token(in: content), !token.isEmpty {
            nextPage.note(in: content)
            return true
        }
        tubeLog.notice("unknown richItem content: \(keys.sorted(), privacy: .public)")
        readValues(of: content, depth: depth)
        return true
    }
}

extension InnerTubeAPI {

    /// Internal accessor so unit tests can exercise the JSON parser without a live network.
    nonisolated func parseVideoGroupForTesting(_ json: [String: Any], title: String?) throws -> VideoGroup {
        try parseVideoGroup(from: json, title: title)
    }

    nonisolated func parseVideoGroup(from json: [String: Any], title: String?) throws -> VideoGroup {
        let feed = VideoFeedParser(JSONNode(json))
        tubeLog.notice(
            "feed '\(title ?? "nil", privacy: .public)': \(feed.videos.count, privacy: .public) videos, \(feed.videos.filter(\.isShort).count, privacy: .public) of them Shorts, next page: \(feed.nextPage.token != nil ? "yes" : "no", privacy: .public)"
        )
        return VideoGroup(title: title, videos: feed.videos, nextPageToken: feed.nextPage.token)
    }
}
