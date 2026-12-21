import Foundation
import Testing

@testable import SmartTubeCore

/// Hide Video Premieres and the card's "Scheduled: …" both go by `isUpcoming` and the start in `publishedAt`.
@Suite("Upcoming videos")
struct UpcomingVideoTests {
    private func localDate(_ month: Int, _ day: Int, hour: Int) -> Date? {
        Calendar(identifier: .gregorian).date(
            from: DateComponents(year: 2026, month: month, day: day, hour: hour))
    }

    @Test("A search result with a start time is upcoming")
    func searchResult() throws {
        let video = try VideoRenderer.video(
            in: JSONNode([
                "videoId": "premiere",
                "upcomingEventData": ["startTime": "1798135200", "isReminderSet": false],
                "thumbnailOverlays": [
                    ["thumbnailOverlayTimeStatusRenderer": ["text": ["simpleText": "UPCOMING"], "style": "UPCOMING"]]
                ],
            ]))
        #expect(video.isUpcoming)
        #expect(video.publishedAt == Date(timeIntervalSince1970: 1_798_135_200))
        #expect(video.duration == nil)
    }

    @Test("A search result that is only marked as upcoming on its thumbnail is upcoming without a start")
    func searchResultWithoutStart() throws {
        let video = try VideoRenderer.video(
            in: JSONNode([
                "videoId": "premiere",
                "thumbnailOverlays": [["thumbnailOverlayTimeStatusRenderer": ["style": "UPCOMING"]]],
            ]))
        #expect(video.isUpcoming)
        #expect(video.publishedAt == nil)
    }

    @Test("A search result that is out is not upcoming")
    func publishedSearchResult() throws {
        let video = try VideoRenderer.video(
            in: JSONNode([
                "videoId": "out", "publishedTimeText": ["simpleText": "2 years ago"],
                "thumbnailOverlays": [
                    ["thumbnailOverlayTimeStatusRenderer": ["text": ["simpleText": "4:05"], "style": "DEFAULT"]]
                ],
            ]))
        #expect(!video.isUpcoming)
        #expect(video.publishedAt != nil)
    }

    @Test(
        "A video on a channel page or beside the player is upcoming until it starts",
        arguments: [
            ("Scheduled for 12/18/26, 10:00\u{202F}PM", true), ("Premieres 12/18/26, 10:00\u{202F}PM", true),
            ("Premiered 2 days ago", false), ("Streamed 1 month ago", false),
        ])
    func lockup(text: String, isUpcoming: Bool) throws {
        let row = ["1 waiting", text].map { ["text": ["content": $0]] }
        let video = try LockupViewModel.video(
            in: JSONNode([
                "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
                "rendererContext": [
                    "commandContext": ["onTap": ["innertubeCommand": ["watchEndpoint": ["videoId": "v"]]]]
                ],
                "metadata": [
                    "lockupMetadataViewModel": [
                        "metadata": ["contentMetadataViewModel": ["metadataRows": [["metadataParts": row]]]]
                    ]
                ],
            ]))
        #expect(video.isUpcoming == isUpcoming)
        if isUpcoming { #expect(video.publishedAt == localDate(12, 18, hour: 22)) }
    }

    @Test("A TV tile is upcoming until it starts", arguments: ["Scheduled for", "Premieres"])
    func tile(prefix: String) throws {
        let video = try TileRenderer.video(
            in: JSONNode([
                "contentType": "TILE_CONTENT_TYPE_VIDEO", "contentId": "v",
                "metadata": [
                    "tileMetadataRenderer": [
                        "lines": [
                            ["lineRenderer": ["items": [["lineItemRenderer": ["text": ["simpleText": "Channel"]]]]]],
                            [
                                "lineRenderer": [
                                    "items": [
                                        ["lineItemRenderer": ["text": ["simpleText": "\(prefix) 5/27/26, 4:00 PM"]]]
                                    ]
                                ]
                            ],
                        ]
                    ]
                ],
            ]))
        #expect(video.isUpcoming)
        #expect(video.publishedAt == localDate(5, 27, hour: 16))
    }
}
