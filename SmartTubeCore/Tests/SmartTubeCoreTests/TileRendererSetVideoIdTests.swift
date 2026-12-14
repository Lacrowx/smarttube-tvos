import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - TileRendererSetVideoIdTests (#157)
//
// The Watch Later playlist, fetched signed in, comes through the TV client, whose videos arrive as
// `tileRenderer` (WEB's `playlistVideoRenderer` is covered by MembersOnlyPlaylistVideoRendererTests).
// `parseTileRenderer` must fill `Video.setVideoId` from `watchEndpoint.playlistSetVideoId`, or removing a
// video from Watch Later has no playlist entry to name.

private func makeTileRendererResponse(_ tile: [String: Any]) -> [String: Any] {
    [
        "contents": [
            "sectionListRenderer": [
                "contents": [
                    [
                        "itemSectionRenderer": [
                            "contents": [["tileRenderer": tile]]
                        ]
                    ]
                ]
            ]
        ]
    ]
}

@Suite("parseTileRenderer setVideoId extraction (#157)")
struct TileRendererSetVideoIdTests {

    @Test("extracts setVideoId from watchEndpoint.playlistSetVideoId")
    func extractsFromWatchEndpoint() throws {
        let tile: [String: Any] = [
            "contentType": "TILE_CONTENT_TYPE_VIDEO",
            "onSelectCommand": [
                "watchEndpoint": [
                    "videoId": "tilevidid",
                    "playlistId": "WL",
                    "playlistSetVideoId": "TOKEN123",
                ]
            ],
            "metadata": [
                "tileMetadataRenderer": ["title": ["simpleText": "Test Video"]]
            ],
        ]
        let response = makeTileRendererResponse(tile)
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(response, title: nil)
        let video = try #require(group.videos.first)
        #expect(video.setVideoId == "TOKEN123")
    }

    @Test("extracts setVideoId from reelWatchEndpoint.playlistSetVideoId for Shorts tiles")
    func extractsFromReelWatchEndpoint() throws {
        let tile: [String: Any] = [
            "contentType": "TILE_CONTENT_TYPE_REEL",
            "onSelectCommand": [
                "reelWatchEndpoint": [
                    "videoId": "reelvidid",
                    "playlistSetVideoId": "TOKEN456",
                ]
            ],
            "metadata": [
                "tileMetadataRenderer": ["title": ["simpleText": "Test Short"]]
            ],
        ]
        let response = makeTileRendererResponse(tile)
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(response, title: nil)
        let video = try #require(group.videos.first)
        #expect(video.setVideoId == "TOKEN456")
    }

    @Test("nil when the watch endpoint has no playlistSetVideoId (regular feeds, not a playlist)")
    func nilWhenNoPlaylistContext() throws {
        let tile: [String: Any] = [
            "contentType": "TILE_CONTENT_TYPE_VIDEO",
            "onSelectCommand": ["watchEndpoint": ["videoId": "tilevidid"]],
            "metadata": [
                "tileMetadataRenderer": ["title": ["simpleText": "Test Video"]]
            ],
        ]
        let response = makeTileRendererResponse(tile)
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(response, title: nil)
        let video = try #require(group.videos.first)
        #expect(video.setVideoId == nil)
    }

    @Test("falls back to a menu item's playlistEditEndpoint setVideoId")
    func extractsFromMenuPlaylistEditEndpoint() throws {
        let tile: [String: Any] = [
            "contentType": "TILE_CONTENT_TYPE_VIDEO",
            "onSelectCommand": ["watchEndpoint": ["videoId": "tilevidid", "playlistId": "WL"]],
            "metadata": [
                "tileMetadataRenderer": ["title": ["simpleText": "Test Video"]]
            ],
            "menu": [
                "menuRenderer": [
                    "items": [
                        [
                            "menuServiceItemRenderer": [
                                "serviceEndpoint": [
                                    "playlistEditEndpoint": [
                                        "playlistId": "WL",
                                        "actions": [["action": "ACTION_REMOVE_VIDEO", "setVideoId": "MENUTOKEN"]],
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ],
        ]
        let response = makeTileRendererResponse(tile)
        let api = InnerTubeAPI()
        let group = try api.parseVideoGroupForTesting(response, title: nil)
        let video = try #require(group.videos.first)
        #expect(video.setVideoId == "MENUTOKEN")
    }
}
