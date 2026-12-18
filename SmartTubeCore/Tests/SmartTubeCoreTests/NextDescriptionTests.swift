import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Title and description from the WEB /next response")
struct NextDescriptionTests {

    private func nextResponse(secondaryInfo: [String: Any]) -> [String: Any] {
        [
            "contents": [
                "twoColumnWatchNextResults": [
                    "results": [
                        "results": [
                            "contents": [
                                ["videoPrimaryInfoRenderer": ["title": ["runs": [["text": "Title"]]]]],
                                ["videoSecondaryInfoRenderer": secondaryInfo],
                            ]
                        ]
                    ]
                ]
            ]
        ]
    }

    @Test func readsTheAttributedDescription() {
        let json = nextResponse(secondaryInfo: ["attributedDescription": ["content": "Hi guys, recipes!"]])
        #expect(InnerTubeAPI().parseDescription(from: json) == "Hi guys, recipes!")
    }

    @Test func readsTheOlderRunsDescription() {
        let json = nextResponse(secondaryInfo: ["description": ["runs": [["text": "Part one, "], ["text": "two"]]]])
        #expect(InnerTubeAPI().parseDescription(from: json) == "Part one, two")
    }

    @Test func anEmptyDescriptionIsNone() {
        let json = nextResponse(secondaryInfo: ["attributedDescription": ["content": ""]])
        #expect(InnerTubeAPI().parseDescription(from: json) == nil)
    }

    @Test func aResponseWithoutOneIsNone() {
        #expect(InnerTubeAPI().parseDescription(from: ["contents": [:]]) == nil)
        #expect(InnerTubeAPI().parseTitle(from: ["contents": [:]]) == nil)
    }

    @Test func listsChaptersFromTwoPanelsOnce() {
        func marker(_ title: String, _ seconds: Int) -> [String: Any] {
            [
                "macroMarkersListItemRenderer": [
                    "title": ["simpleText": title], "onTap": ["watchEndpoint": ["startTimeSeconds": seconds]],
                ]
            ]
        }
        let list: [String: Any] = ["contents": [marker("Intro", 0), marker("Part two", 90)]]
        let panel: [String: Any] = [
            "engagementPanelSectionListRenderer": ["content": ["macroMarkersListRenderer": list]]
        ]
        let chapters = InnerTubeAPI().parseChapters(from: ["engagementPanels": [panel, panel]])
        #expect(chapters.map(\.title) == ["Intro", "Part two"])
    }

    @Test func readsTheLargestImageOfAChapter() {
        func marker(_ title: String, _ seconds: Int, thumbnails: [[String: Any]]) -> [String: Any] {
            [
                "macroMarkersListItemRenderer": [
                    "title": ["simpleText": title], "onTap": ["watchEndpoint": ["startTimeSeconds": seconds]],
                    "thumbnail": ["thumbnails": thumbnails],
                ]
            ]
        }
        let sizes: [[String: Any]] = [
            ["url": "https://i.ytimg.com/vi/x/small.jpg", "width": 168],
            ["url": "https://i.ytimg.com/vi/x/large.jpg", "width": 336],
        ]
        let list = [marker("Intro", 0, thumbnails: sizes), marker("No image", 90, thumbnails: [])]
        let chapters = InnerTubeAPI().parseChapters(from: ["contents": list])
        #expect(chapters.map(\.thumbnailURL) == [URL(string: "https://i.ytimg.com/vi/x/large.jpg"), nil])
    }

    @Test func readsThePrimaryInfoTitle() {
        let json = nextResponse(secondaryInfo: [:])
        #expect(InnerTubeAPI().parseTitle(from: json) == "Title")
    }
}
