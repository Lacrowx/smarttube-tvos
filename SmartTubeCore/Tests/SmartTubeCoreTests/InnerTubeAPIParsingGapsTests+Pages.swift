import Foundation
import Testing

@testable import SmartTubeCore

extension InnerTubeAPIParsingGapsTests {
    // MARK: - Multiple items

    @Test("Three richItemRenderer entries all produce three Videos")
    func multipleRichItemRenderersAllParsed() throws {
        func makeItem(_ videoId: String) -> [String: Any] {
            [
                "richItemRenderer": [
                    "content": [
                        "videoRenderer": [
                            "videoId": videoId,
                            "title": ["runs": [["text": "Video \(videoId)"]]],
                            "ownerText": ["runs": [["text": "Channel"]]],
                            "thumbnail": [
                                "thumbnails": [
                                    ["url": "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"]
                                ]
                            ],
                            "navigationEndpoint": ["watchEndpoint": ["videoId": videoId]],
                        ]
                    ]
                ]
            ]
        }
        let mockResponse: [String: Any] = [
            "contents": [
                "twoColumnBrowseResultsRenderer": [
                    "tabs": [
                        [
                            "tabRenderer": [
                                "content": [
                                    "richGridRenderer": [
                                        "contents": [
                                            makeItem("video1_AAAAA"),
                                            makeItem("video2_BBBBB"),
                                            makeItem("video3_CCCCC"),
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
        #expect(group.videos.count == 3, "All three richItemRenderer items should be parsed")
        let ids = Set(group.videos.map { $0.id })
        #expect(ids.contains("video1_AAAAA"))
        #expect(ids.contains("video2_BBBBB"))
        #expect(ids.contains("video3_CCCCC"))
    }

    @Test("richItemRenderer wrapping reelItemRenderer is tagged isShort = true")
    func richItemRendererWithReelEndpointIsShort() throws {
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
                                                        "reelItemRenderer": [
                                                            "videoId": "reel1234567",
                                                            "headline": ["simpleText": "My Short"],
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
        #expect(video.id == "reel1234567")
        #expect(video.isShort, "richItemRenderer wrapping reelItemRenderer must be isShort = true")
    }

    // MARK: - Continuation / nextPageToken

    @Test("continuationItemRenderer token is extracted as nextPageToken")
    func nextPageTokenExtracted() throws {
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
                                                            "videoId": "video1_AAAAA",
                                                            "title": ["runs": [["text": "Test"]]],
                                                            "ownerText": ["runs": [["text": "Ch"]]],
                                                            "thumbnail": [
                                                                "thumbnails": [
                                                                    [
                                                                        "url":
                                                                            "https://i.ytimg.com/vi/video1_AAAAA/hqdefault.jpg"
                                                                    ]
                                                                ]
                                                            ],
                                                            "navigationEndpoint": [
                                                                "watchEndpoint": ["videoId": "video1_AAAAA"]
                                                            ],
                                                        ]
                                                    ]
                                                ]
                                            ],
                                            [
                                                "continuationItemRenderer": [
                                                    "continuationEndpoint": [
                                                        "continuationCommand": [
                                                            "token": "CONTINUATION_TOKEN_XYZ"
                                                        ]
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
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(mockResponse, title: "Home")
        #expect(group.nextPageToken == "CONTINUATION_TOKEN_XYZ")
    }
}
