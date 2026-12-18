import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - VideoPublishAgeParserTests
//
// Video.publishedAt is filled from the relative-date string in parseVideoRenderer, parseLockupViewModel and
// parseTileRenderer.
//
// All assertions are pure value transforms — no SwiftUI, no network.

// MARK: - Helpers

/// Wraps a videoRenderer in the minimal sectionListRenderer structure for parseVideoGroupForTesting.
private func makeVideoRendererAgeResponse(_ renderer: [String: Any]) -> [String: Any] {
    [
        "contents": [
            "sectionListRenderer": [
                "contents": [
                    [
                        "itemSectionRenderer": [
                            "contents": [["videoRenderer": renderer]]
                        ]
                    ]
                ]
            ]
        ]
    ]
}

/// Wraps a lockupViewModel in the minimal structure that the walker handles at the dict level.
private func makeLockupViewModelAgeResponse(_ lockup: [String: Any]) -> [String: Any] {
    [
        "contents": [
            "sectionListRenderer": [
                "contents": [
                    [
                        "itemSectionRenderer": [
                            "contents": [["lockupViewModel": lockup]]
                        ]
                    ]
                ]
            ]
        ]
    ]
}

/// Returns the approximate expected Date for a relative string like "2 years ago".
private func approximateDate(yearsAgo: Int) -> Date {
    Date(timeIntervalSinceNow: -TimeInterval(yearsAgo * 365 * 86_400))
}

// MARK: - parseVideoRenderer publishedAt

@Suite("Task #97 — parseVideoRenderer publishedAt extraction")
struct VideoRendererPublishAgeTests {

    // A minimal valid videoRenderer dict with a publishedTimeText.simpleText field.
    private func makeRenderer(publishedTimeText: Any?) -> [String: Any] {
        var r: [String: Any] = [
            "videoId": "testvidid",
            "title": ["simpleText": "Test Video"],
            "ownerText": [
                "runs": [
                    [
                        "text": "Test Channel",
                        "navigationEndpoint": ["browseEndpoint": ["browseId": "UCtest"]],
                    ]
                ]
            ],
            "thumbnail": ["thumbnails": [["url": "https://i.ytimg.com/vi/testvidid/hqdefault.jpg"]]],
        ]
        if let pubText = publishedTimeText {
            r["publishedTimeText"] = pubText
        }
        return r
    }

    @Test("parseVideoRenderer with simpleText publishedTimeText populates publishedAt")
    func videoRenderer_simpleText_populatesPublishedAt() throws {
        let response = makeVideoRendererAgeResponse(
            makeRenderer(
                publishedTimeText: ["simpleText": "2 years ago"]
            ))
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(response, title: nil)
        let video = try #require(group.videos.first, "Expected at least one video from response")
        let publishedAt = try #require(video.publishedAt, "publishedAt should be non-nil for '2 years ago'")
        let expectedDate = approximateDate(yearsAgo: 2)
        // Allow 7-day tolerance for calendar approximations in parseRelativeDate.
        #expect(
            abs(publishedAt.timeIntervalSince(expectedDate)) < 7 * 86_400,
            "publishedAt should be approximately 2 years ago")
    }

    @Test("parseVideoRenderer with runs publishedTimeText populates publishedAt")
    func videoRenderer_runsText_populatesPublishedAt() throws {
        let response = makeVideoRendererAgeResponse(
            makeRenderer(
                publishedTimeText: ["runs": [["text": "3 months ago"]]]
            ))
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(response, title: nil)
        let video = try #require(group.videos.first, "Expected at least one video from response")
        #expect(
            video.publishedAt != nil,
            "publishedAt should be non-nil for runs-format '3 months ago'")
    }

    @Test("parseVideoRenderer without publishedTimeText leaves publishedAt nil")
    func videoRenderer_noPublishedTimeText_publishedAtIsNil() throws {
        let response = makeVideoRendererAgeResponse(makeRenderer(publishedTimeText: nil))
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(response, title: nil)
        let video = try #require(group.videos.first, "Expected at least one video from response")
        #expect(
            video.publishedAt == nil,
            "publishedAt should be nil when publishedTimeText is absent from JSON")
    }
}

// MARK: - parseLockupViewModel publishedAt

@Suite("Task #97 — parseLockupViewModel publishedAt extraction")
struct LockupViewModelPublishAgeTests {

    /// Builds a minimal valid lockupViewModel with configurable metadataRows.
    private func makeLockup(metadataRows: [[String: Any]]) -> [String: Any] {
        [
            "rendererContext": [
                "commandContext": [
                    "onTap": [
                        "innertubeCommand": [
                            "watchEndpoint": ["videoId": "lockupvid"]
                        ]
                    ]
                ]
            ],
            "metadata": [
                "lockupMetadataViewModel": [
                    "title": ["content": "Lockup Video"],
                    "metadata": [
                        "contentMetadataViewModel": [
                            "metadataRows": metadataRows
                        ]
                    ],
                ]
            ],
            "contentImage": [
                "thumbnailViewModel": [
                    "image": ["thumbnails": [["url": "https://i.ytimg.com/vi/lockupvid/hqdefault.jpg"]]]
                ]
            ],
        ]
    }

    @Test("parseLockupViewModel extracts publishedAt from second metadataRow")
    func lockupViewModel_secondRow_populatesPublishedAt() throws {
        let rows: [[String: Any]] = [
            ["metadataParts": [["text": ["content": "Channel Name"]]]],
            // Row 1: view count + published date (both in same row — mirrors real YouTube layout)
            [
                "metadataParts": [
                    ["text": ["content": "1.2M views"]],
                    ["text": ["content": "2 years ago"]],
                ]
            ],
        ]
        let response = makeLockupViewModelAgeResponse(makeLockup(metadataRows: rows))
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(response, title: nil)
        let video = try #require(group.videos.first, "Expected at least one video from lockupViewModel response")
        let publishedAt = try #require(
            video.publishedAt, "publishedAt should be non-nil when metadataRows contain '2 years ago'")
        let expectedDate = approximateDate(yearsAgo: 2)
        #expect(
            abs(publishedAt.timeIntervalSince(expectedDate)) < 7 * 86_400,
            "publishedAt should be approximately 2 years ago")
    }

    /// What YouTube's related videos carry since 2026: "11mo ago" instead of "11 months ago".
    @Test(
        "parseLockupViewModel reads abbreviated dates and spells them out",
        arguments: [
            ("5m ago", "5 minutes ago", 5.0 / 1440), ("3h ago", "3 hours ago", 3.0 / 24), ("1d ago", "1 day ago", 1),
            ("2w ago", "2 weeks ago", 14), ("11mo ago", "11 months ago", 330), ("16y ago", "16 years ago", 5840),
            ("Streamed 2w ago", "Streamed 2 weeks ago", 14), ("2 years ago", "2 years ago", 730),
        ] as [(String, String, Double)])
    func lockupViewModel_abbreviatedDate(text: String, spelledOut: String, days: Double) throws {
        let rows: [[String: Any]] = [
            ["metadataParts": [["text": ["content": "Channel Name"]]]],
            ["metadataParts": [["text": ["content": "1.9M"]], ["text": ["content": text]]]],
        ]
        let response = makeLockupViewModelAgeResponse(makeLockup(metadataRows: rows))
        let group = try InnerTubeAPI().parseVideoGroupForTesting(response, title: nil)
        let video = try #require(group.videos.first)
        let publishedAt = try #require(video.publishedAt)
        #expect(abs(-publishedAt.timeIntervalSinceNow - days * 86_400) < 60)
        #expect(video.publishedTimeText == spelledOut)
        #expect(video.viewCount == 1_900_000)
    }

    @Test("A number far too large for an age is no date")
    func hugeAge() {
        #expect(InnerTubeAPI().parseRelativeDate("999999999999999999 years ago") == nil)
    }

    @Test("A richItemRenderer video without a date takes its section's")
    func richItemTakesSectionDate() throws {
        let renderer: [String: Any] = ["videoId": "vid1", "title": ["simpleText": "Video"]]
        let section: [String: Any] = [
            "header": ["itemSectionHeaderRenderer": ["title": ["simpleText": "Yesterday"]]],
            "contents": [["richItemRenderer": ["content": ["videoRenderer": renderer]]]],
        ]
        let response: [String: Any] = [
            "contents": ["sectionListRenderer": ["contents": [["itemSectionRenderer": section]]]]
        ]
        let group = try InnerTubeAPI().parseVideoGroupForTesting(response, title: nil)
        let video = try #require(group.videos.first)
        #expect(video.publishedAt != nil)
    }

    @Test("parseLockupViewModel with no relative-date text leaves publishedAt nil")
    func lockupViewModel_noRelativeDate_publishedAtIsNil() throws {
        let rows: [[String: Any]] = [
            ["metadataParts": [["text": ["content": "Channel Name"]]]],
            ["metadataParts": [["text": ["content": "1.2M views"]]]],
        ]
        let response = makeLockupViewModelAgeResponse(makeLockup(metadataRows: rows))
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(response, title: nil)
        let video = try #require(group.videos.first, "Expected at least one video from lockupViewModel response")
        #expect(
            video.publishedAt == nil,
            "publishedAt should be nil when no row contains a relative date string")
    }
}
