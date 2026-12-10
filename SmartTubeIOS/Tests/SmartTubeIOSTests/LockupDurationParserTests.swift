import Foundation
import Testing

@testable import SmartTubeIOSCore

/// lockupViewModel items (WEB related videos, Home "Because You Watched") carry their length
/// only as a badge on the thumbnail. Without it, cards showed no duration.
@Suite("parseLockupViewModel duration from the thumbnail badge")
struct LockupDurationParserTests {

    private func makeResponse(overlays: [[String: Any]]?) -> [String: Any] {
        var thumbnailViewModel: [String: Any] = [
            "image": ["thumbnails": [["url": "https://i.ytimg.com/vi/lockupvid/hqdefault.jpg"]]]
        ]
        if let overlays { thumbnailViewModel["overlays"] = overlays }
        let lockup: [String: Any] = [
            "rendererContext": [
                "commandContext": [
                    "onTap": ["innertubeCommand": ["watchEndpoint": ["videoId": "lockupvid"]]]
                ]
            ],
            "metadata": [
                "lockupMetadataViewModel": [
                    "title": ["content": "Lockup Video"],
                    "metadata": [
                        "contentMetadataViewModel": [
                            "metadataRows": [
                                ["metadataParts": [["text": ["content": "Channel Name"]]]],
                                ["metadataParts": [["text": ["content": "1.2M views"]]]],
                            ]
                        ]
                    ],
                ]
            ],
            "contentImage": ["thumbnailViewModel": thumbnailViewModel],
        ]
        return [
            "contents": [
                "sectionListRenderer": [
                    "contents": [["itemSectionRenderer": ["contents": [["lockupViewModel": lockup]]]]]
                ]
            ]
        ]
    }

    /// `sending`: each test builds its response locally and hands it over to the API actor.
    private func parse(_ response: sending [String: Any]) async throws -> Video {
        let group = try await InnerTubeAPI().parseVideoGroupForTesting(response, title: nil)
        return try #require(group.videos.first)
    }

    @Test("thumbnailOverlayBadgeViewModel badge gives the duration")
    func overlayBadge() async throws {
        let overlays: [[String: Any]] = [
            [
                "thumbnailOverlayBadgeViewModel": [
                    "thumbnailBadges": [["thumbnailBadgeViewModel": ["text": "12:34"]]]
                ]
            ]
        ]
        let video = try await parse(makeResponse(overlays: overlays))
        #expect(video.duration == 754)
        #expect(video.viewCount == 1_200_000)
    }

    @Test("thumbnailBottomOverlayViewModel badge gives an hour-long duration")
    func bottomOverlayBadge() async throws {
        let overlays: [[String: Any]] = [
            ["thumbnailBottomOverlayViewModel": ["badges": [["thumbnailBadgeViewModel": ["text": "1:02:03"]]]]]
        ]
        let video = try await parse(makeResponse(overlays: overlays))
        #expect(video.duration == 3723)
    }

    @Test("A LIVE badge or no overlays leaves the duration nil")
    func noDuration() async throws {
        let live: [[String: Any]] = [
            [
                "thumbnailOverlayBadgeViewModel": [
                    "thumbnailBadges": [["thumbnailBadgeViewModel": ["text": "LIVE"]]]
                ]
            ]
        ]
        let liveVideo = try await parse(makeResponse(overlays: live))
        let bareVideo = try await parse(makeResponse(overlays: nil))
        #expect(liveVideo.duration == nil)
        #expect(bareVideo.duration == nil)
    }
}
