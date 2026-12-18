import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

/// Reads the WEB Home feed as rows: each shelf, and the feed's own grid items (signed-out Home
/// lists them between the shelves).
struct HomeShelvesParser {
    private(set) var shelves: [VideoGroup] = []
    private(set) var gridVideos: [Video] = []
    private(set) var nextPage = NextPage()
    private(set) var report = ParseReport()

    private static let shelfRenderers = [("richShelfRenderer", "contents"), ("reelShelfRenderer", "items")]

    /// Ads and promotions.
    private static let adRenderers: Set<String> = [
        "adSlotRenderer", "adRenderer", "promotedSparklesVideoRenderer", "promotedVideoRenderer",
        "adBreakServiceRenderer", "movingThumbnailRenderer",
    ]

    init(_ answer: JSONNode) { read(answer) }

    private mutating func read(_ answer: JSONNode) {
        for node in answer.list { read(node) }
        guard let object = answer.object else { return }
        nextPage.note(in: answer)
        if let (shelf, items) = Self.shelfRenderers.first(where: { answer[$0.0].object != nil }) {
            let videos = videos(in: answer[shelf, items])
            if !videos.isEmpty {
                shelves.append(VideoGroup(title: answer[shelf, "title"].text, videos: videos, layout: .row))
            }
        } else if answer["richItemRenderer"].object != nil {
            nextPage.note(in: answer["richItemRenderer", "content"])
            if !nextPage.isInShelf { gridVideos += videos(in: answer) }
        } else if let section = answer["richSectionRenderer", "content"].object {
            // A section's token pages the section.
            if isAd(section) { return }
            nextPage.enterShelf()
            for value in object.values { read(JSONNode(value)) }
            nextPage.leaveShelf()
        } else if !answer["continuationItemRenderer"].exists {
            for value in object.values { read(JSONNode(value)) }
        }
    }

    private mutating func isAd(_ object: [String: Any]) -> Bool {
        guard let ad = object.keys.first(where: Self.adRenderers.contains) else { return false }
        report.addDropped(ad, reason: "ad")
        return true
    }

    private mutating func videos(in contents: JSONNode) -> [Video] {
        var videos: [Video] = []
        contents.forEachObject { node in
            if let (key, result) = InnerTubeAPI.videoItem(in: node) {
                report.add(key, result)
                if let video = try? result.get() { videos.append(video) }
                return false
            }
            return node["continuationItemRenderer"].object == nil && !isAd(node.object ?? [:])
        }
        return videos
    }
}

extension InnerTubeAPI {

    /// Title of the Home feed's grid row and of its flat fallback.
    static let homeFeedTitle = "Home"

    /// Internal accessor so unit tests can exercise the multi-shelf home row parser without a live network.
    nonisolated func parseVideoGroupRowsForTesting(_ json: [String: Any]) -> [VideoGroup] {
        parseVideoGroupRows(from: json)
    }

    /// Home as rows, the grid's first, with the next page's token on the last one. One flat group
    /// when the answer has no shelves (the signed-in TV feed).
    nonisolated func parseVideoGroupRows(from json: [String: Any]) -> [VideoGroup] {
        let home = HomeShelvesParser(JSONNode(json))
        var rows = home.shelves
        guard !rows.isEmpty else {
            return (try? parseVideoGroup(from: json, title: Self.homeFeedTitle)).map { [$0] } ?? []
        }
        tubeLog.notice("Home shelves: \(home.report.description, privacy: .public)")
        if !home.gridVideos.isEmpty {
            rows.insert(VideoGroup(title: Self.homeFeedTitle, videos: home.gridVideos, layout: .row), at: 0)
        }
        rows[rows.count - 1].nextPageToken = home.nextPage.token
        return rows
    }
}
