import Foundation
import Testing

@testable import SmartTubeCore

/// Each renderer has YouTube's 4K label in another place.
@Suite("4K and 8K badges")
struct ResolutionBadgeTests {

    private func parse(_ item: sending [String: Any]) throws -> Video {
        let group = try InnerTubeAPI().parseVideoGroupForTesting(["contents": [item]], title: nil)
        return try #require(group.videos.first)
    }

    private func label(_ text: String) -> [String: Any] {
        ["metadataBadgeRenderer": ["style": "BADGE_STYLE_TYPE_SIMPLE", "label": text]]
    }

    private func tile(details: [[String: Any]]) -> [String: Any] {
        let lines: [[[String: Any]]] = [[["text": ["simpleText": "Channel"]]], details]
        return [
            "tileRenderer": [
                "contentType": "TILE_CONTENT_TYPE_VIDEO",
                "onSelectCommand": ["watchEndpoint": ["videoId": "tile"]],
                "metadata": [
                    "tileMetadataRenderer": [
                        "lines": lines.map { line in
                            ["lineRenderer": ["items": line.map { ["lineItemRenderer": $0] }]]
                        }
                    ]
                ],
            ]
        ]
    }

    @Test("a TV tile has it between New and the views")
    func tvTile() throws {
        let video = try parse(
            tile(details: [["badge": label("New")], ["badge": label("4K")], ["text": ["simpleText": "298K views"]]]))
        #expect(video.resolutionBadge == "4K")
        #expect(video.viewCount == 298_000)
    }

    @Test("a TV tile can be 8K")
    func tvTile8K() throws {
        #expect(try parse(tile(details: [["badge": label("8K")]])).resolutionBadge == "8K")
    }

    @Test("a video with other badges has none")
    func otherBadges() throws {
        let video = try parse(tile(details: [["badge": label("New")], ["badge": label("Auto-dubbed")]]))
        #expect(video.resolutionBadge == nil)
    }

    @Test("a search result has it in its badges")
    func searchResult() throws {
        let video = try parse(["videoRenderer": ["videoId": "search", "badges": [label("4K"), label("CC")]]])
        #expect(video.resolutionBadge == "4K")
    }

    @Test("the history and the queue keep it")
    func storedLists() {
        let video = Video(id: "v", title: "t", channelTitle: "c", badges: ["4K"])
        #expect(video.slimmedForStorage.resolutionBadge == "4K")
    }
}
