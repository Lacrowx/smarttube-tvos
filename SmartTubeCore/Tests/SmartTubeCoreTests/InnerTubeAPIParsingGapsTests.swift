import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - InnerTubeAPI Parsing Gap Tests

@Suite("InnerTube API Parsing Gaps")
struct InnerTubeAPIParsingGapsTests {

    // MARK: - Shorts tagging

    @Test("tileRenderer with TILE_STYLE_YTLR_SHORTS style is tagged isShort = true")
    func tileRendererShortsTagged() throws {
        let mockResponse: [String: Any] = [
            "contents": [
                "sectionListRenderer": [
                    "contents": [
                        [
                            "itemSectionRenderer": [
                                "contents": [
                                    [
                                        "tileRenderer": [
                                            "contentType": "TILE_CONTENT_TYPE_VIDEO",
                                            "style": "TILE_STYLE_YTLR_SHORTS",
                                            "contentId": "short1234567",
                                            "metadata": [
                                                "tileMetadataRenderer": [
                                                    "title": ["simpleText": "A Short"]
                                                ]
                                            ],
                                            "onSelectCommand": [
                                                "watchEndpoint": ["videoId": "short1234567"]
                                            ],
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(mockResponse, title: "History")
        let video = try #require(group.videos.first)
        #expect(video.isShort, "TILE_STYLE_YTLR_SHORTS tile must be tagged isShort = true")
    }

    @Test("tileRenderer with reelWatchEndpoint on onSelectCommand is tagged isShort = true")
    func tileRendererReelWatchEndpointTaggedShort() throws {
        // TVHTML5 subscriptions feed: Shorts tiles carry reelWatchEndpoint instead of
        // TILE_STYLE_YTLR_SHORTS style or overlay SHORTS style.
        let mockResponse: [String: Any] = [
            "contents": [
                "sectionListRenderer": [
                    "contents": [
                        [
                            "itemSectionRenderer": [
                                "contents": [
                                    [
                                        "tileRenderer": [
                                            "contentType": "TILE_CONTENT_TYPE_VIDEO",
                                            "contentId": "reelShort1234",
                                            "metadata": [
                                                "tileMetadataRenderer": [
                                                    "title": ["simpleText": "A Reel Short"]
                                                ]
                                            ],
                                            "onSelectCommand": [
                                                "reelWatchEndpoint": ["videoId": "reelShort1234"]
                                            ],
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(mockResponse, title: "Subscriptions")
        let video = try #require(group.videos.first)
        #expect(video.id == "reelShort1234")
        #expect(video.isShort, "tileRenderer with reelWatchEndpoint must be tagged isShort = true")
    }

    @Test(
        "tileRenderer with reelWatchEndpoint nested under navigationEndpoint.innertubeCommand is tagged isShort = true")
    func tileRendererNavEndpointInnertubeCommandReelEndpointTaggedShort() throws {
        // Some TV-client subs tiles carry the reelWatchEndpoint inside
        // navigationEndpoint.innertubeCommand rather than directly on navigationEndpoint.
        let mockResponse: [String: Any] = [
            "contents": [
                "sectionListRenderer": [
                    "contents": [
                        [
                            "itemSectionRenderer": [
                                "contents": [
                                    [
                                        "tileRenderer": [
                                            "contentType": "TILE_CONTENT_TYPE_VIDEO",
                                            "contentId": "navInnerShort1",
                                            "metadata": [
                                                "tileMetadataRenderer": [
                                                    "title": ["simpleText": "Nav Inner Short"]
                                                ]
                                            ],
                                            "navigationEndpoint": [
                                                "innertubeCommand": [
                                                    "reelWatchEndpoint": ["videoId": "navInnerShort1"]
                                                ]
                                            ],
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(mockResponse, title: "Subscriptions")
        let video = try #require(group.videos.first)
        #expect(video.id == "navInnerShort1")
        #expect(
            video.isShort,
            "tileRenderer with navigationEndpoint.innertubeCommand.reelWatchEndpoint must be tagged isShort = true")
    }

    @Test("videoRenderer with reelWatchEndpoint is tagged isShort = true")
    func videoRendererReelEndpointTaggedShort() throws {
        let mockResponse: [String: Any] = [
            "contents": [
                "twoColumnBrowseResultsRenderer": [
                    "tabs": [
                        [
                            "tabRenderer": [
                                "content": [
                                    "richGridRenderer": [
                                        "contents": [
                                            [
                                                "richItemRenderer": [
                                                    "content": [
                                                        "videoRenderer": [
                                                            "videoId": "short1234567",
                                                            "title": ["runs": [["text": "A Short Video"]]],
                                                            "ownerText": ["runs": [["text": "Channel"]]],
                                                            "thumbnail": [
                                                                "thumbnails": [
                                                                    [
                                                                        "url":
                                                                            "https://i.ytimg.com/vi/short1234567/hqdefault.jpg"
                                                                    ]
                                                                ]
                                                            ],
                                                            "navigationEndpoint": [
                                                                "reelWatchEndpoint": ["videoId": "short1234567"]
                                                            ],
                                                        ]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(mockResponse, title: "Home")
        let video = try #require(group.videos.first)
        #expect(video.isShort, "videoRenderer with reelWatchEndpoint must be tagged isShort = true")
    }

    @Test("videoRenderer with thumbnailOverlayTimeStatusRenderer SHORTS style is tagged isShort = true")
    func videoRendererShortsOverlayStyleTaggedShort() throws {
        // Subscriptions feed omits reelWatchEndpoint; uses thumbnailOverlayTimeStatusRenderer.style == "SHORTS"
        let mockResponse: [String: Any] = [
            "contents": [
                "sectionListRenderer": [
                    "contents": [
                        [
                            "itemSectionRenderer": [
                                "contents": [
                                    [
                                        "shelfRenderer": [
                                            "content": [
                                                "horizontalListRenderer": [
                                                    "items": [
                                                        [
                                                            "gridVideoRenderer": [
                                                                "videoId": "subsShort123",
                                                                "title": ["runs": [["text": "A Subs Short"]]],
                                                                "shortBylineText": ["runs": [["text": "Fly-N"]]],
                                                                "thumbnail": [
                                                                    "thumbnails": [
                                                                        [
                                                                            "url":
                                                                                "https://i.ytimg.com/vi/subsShort123/hqdefault.jpg"
                                                                        ]
                                                                    ]
                                                                ],
                                                                "navigationEndpoint": [
                                                                    "watchEndpoint": ["videoId": "subsShort123"]
                                                                ],
                                                                "thumbnailOverlays": [
                                                                    [
                                                                        "thumbnailOverlayTimeStatusRenderer": [
                                                                            "text": ["simpleText": "0:22"],
                                                                            "style": "SHORTS",
                                                                        ]
                                                                    ]
                                                                ],
                                                            ]
                                                        ]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(mockResponse, title: "Subscriptions")
        let video = try #require(group.videos.first)
        #expect(video.id == "subsShort123")
        #expect(
            video.isShort,
            "videoRenderer with thumbnailOverlayTimeStatusRenderer.style == SHORTS must be tagged isShort = true even without reelWatchEndpoint"
        )
    }

    @Test("videoRenderer with SHORTS overlay but duration > 180 s is NOT tagged isShort")
    func videoRendererShortsOverlayLongDurationNotShort() throws {
        // Regression for vkUokV3Xwp8: a regular video in a Shorts-adjacent shelf carries the
        // SHORTS overlay style but has a duration > 180 s — must NOT be classified as a Short.
        let mockResponse: [String: Any] = [
            "contents": [
                "sectionListRenderer": [
                    "contents": [
                        [
                            "itemSectionRenderer": [
                                "contents": [
                                    [
                                        "shelfRenderer": [
                                            "content": [
                                                "horizontalListRenderer": [
                                                    "items": [
                                                        [
                                                            "gridVideoRenderer": [
                                                                "videoId": "longVideoFalseShort",
                                                                "title": [
                                                                    "runs": [["text": "A 10-minute regular video"]]
                                                                ],
                                                                "shortBylineText": ["runs": [["text": "Channel"]]],
                                                                "thumbnail": [
                                                                    "thumbnails": [
                                                                        [
                                                                            "url":
                                                                                "https://i.ytimg.com/vi/longVideoFalseShort/hqdefault.jpg"
                                                                        ]
                                                                    ]
                                                                ],
                                                                "navigationEndpoint": [
                                                                    "watchEndpoint": ["videoId": "longVideoFalseShort"]
                                                                ],
                                                                "lengthText": ["simpleText": "10:15"],
                                                                "thumbnailOverlays": [
                                                                    [
                                                                        "thumbnailOverlayTimeStatusRenderer": [
                                                                            "text": ["simpleText": "10:15"],
                                                                            "style": "SHORTS",
                                                                        ]
                                                                    ]
                                                                ],
                                                            ]
                                                        ]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(mockResponse, title: "Feed")
        let video = try #require(group.videos.first)
        #expect(video.id == "longVideoFalseShort")
        #expect(
            !video.isShort,
            "videoRenderer with SHORTS overlay but duration 10:15 (615 s) must NOT be tagged isShort = true")
    }

    @Test("videoRenderer with SHORTS overlay at exactly 180 s boundary is tagged isShort")
    func videoRendererShortsOverlayBoundaryDurationIsShort() throws {
        // Boundary: exactly 180 s with SHORTS overlay → must be classified as a Short.
        let mockResponse: [String: Any] = [
            "contents": [
                "sectionListRenderer": [
                    "contents": [
                        [
                            "itemSectionRenderer": [
                                "contents": [
                                    [
                                        "shelfRenderer": [
                                            "content": [
                                                "horizontalListRenderer": [
                                                    "items": [
                                                        [
                                                            "gridVideoRenderer": [
                                                                "videoId": "boundaryShort180",
                                                                "title": ["runs": [["text": "Exactly 3-minute short"]]],
                                                                "shortBylineText": ["runs": [["text": "Creator"]]],
                                                                "thumbnail": [
                                                                    "thumbnails": [
                                                                        [
                                                                            "url":
                                                                                "https://i.ytimg.com/vi/boundaryShort180/hqdefault.jpg"
                                                                        ]
                                                                    ]
                                                                ],
                                                                "navigationEndpoint": [
                                                                    "watchEndpoint": ["videoId": "boundaryShort180"]
                                                                ],
                                                                "lengthText": ["simpleText": "3:00"],
                                                                "thumbnailOverlays": [
                                                                    [
                                                                        "thumbnailOverlayTimeStatusRenderer": [
                                                                            "text": ["simpleText": "3:00"],
                                                                            "style": "SHORTS",
                                                                        ]
                                                                    ]
                                                                ],
                                                            ]
                                                        ]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(mockResponse, title: "Feed")
        let video = try #require(group.videos.first)
        #expect(video.id == "boundaryShort180")
        #expect(
            video.isShort,
            "videoRenderer with SHORTS overlay and duration exactly 3:00 (180 s) must be tagged isShort = true")
    }

    @Test("Empty JSON response produces an empty VideoGroup")
    func emptyContentsReturnsEmptyGroup() throws {
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting([:], title: nil)
        #expect(group.videos.isEmpty)
    }
}

// MARK: - Helpers

func makeTileResponse(
    videoId: String,
    useInnertubeWrapper: Bool,
    useNavigation: Bool
) -> [String: Any] {
    let onSelectCommand: [String: Any]
    if useInnertubeWrapper {
        onSelectCommand = ["innertubeCommand": ["watchEndpoint": ["videoId": videoId]]]
    } else if !useNavigation {
        onSelectCommand = ["watchEndpoint": ["videoId": videoId]]
    } else {
        onSelectCommand = [:]
    }

    var tileRenderer: [String: Any] = [
        "contentType": "TILE_CONTENT_TYPE_VIDEO",
        "onSelectCommand": onSelectCommand,
        "metadata": ["tileMetadataRenderer": ["title": ["simpleText": "Test Video"]]],
    ]
    if useNavigation {
        tileRenderer["navigationEndpoint"] = ["watchEndpoint": ["videoId": videoId]]
    }

    return [
        "contents": [
            "sectionListRenderer": [
                "contents": [
                    [
                        "itemSectionRenderer": [
                            "contents": [
                                ["tileRenderer": tileRenderer]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]
}
