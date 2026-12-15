import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - VideoItemRendererTableTests
//
// Every item renderer in `InnerTubeAPI.videoItemRenderers` is found by each feed walker: the
// flat feed parser, the Home shelf parser and the related-videos parser.

@Suite("Item renderer table")
struct VideoItemRendererTableTests {

    /// A minimal renderer of each key that parses into a video with `id`.
    private static func fixture(_ key: String, id: String) -> [String: Any]? {
        let watch: [String: Any] = ["watchEndpoint": ["videoId": id]]
        switch key {
        case "tileRenderer":
            return ["contentType": "TILE_CONTENT_TYPE_VIDEO", "onSelectCommand": watch]
        case "videoRenderer", "gridVideoRenderer", "reelItemRenderer", "compactVideoRenderer",
            "playlistVideoRenderer":
            return ["videoId": id]
        case "lockupViewModel":
            return [
                "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
                "rendererContext": ["commandContext": ["onTap": ["innertubeCommand": watch]]],
            ]
        case "shortsLockupViewModel":
            return ["onTap": ["innertubeCommand": ["reelWatchEndpoint": ["videoId": id]]]]
        default:
            return nil
        }
    }

    private static let keys = InnerTubeAPI.videoItemRenderers.map(\.key)

    private static func items() throws -> [[String: Any]] {
        try keys.map { key in
            [key: try #require(fixture(key, id: "id-\(key)"), "add a fixture for \(key)")]
        }
    }

    private static var expectedIDs: [String] { keys.map { "id-\($0)" } }

    @Test("the flat feed parser reads every renderer")
    func flatFeed() throws {
        let group = try InnerTubeAPI().parseVideoGroupForTesting(["contents": try Self.items()], title: nil)
        #expect(group.videos.map(\.id) == Self.expectedIDs)
    }

    @Test("the Home shelf parser reads every renderer")
    func homeShelf() throws {
        let json: [String: Any] = ["richShelfRenderer": ["contents": try Self.items()]]
        let rows = InnerTubeAPI().parseVideoGroupRowsForTesting(json)
        #expect(rows.first?.videos.map(\.id) == Self.expectedIDs)
    }

    @Test("the related-videos parser reads every renderer")
    func relatedVideos() throws {
        let json: [String: Any] = ["secondaryResults": ["results": try Self.items()]]
        #expect(InnerTubeAPI().parseRelatedVideos(from: json).map(\.id) == Self.expectedIDs)
    }

    @Test("a video listed twice is related once")
    func relatedSkipsRepeats() throws {
        let item = try #require(Self.fixture("compactVideoRenderer", id: "same"))
        let other = try #require(Self.fixture("compactVideoRenderer", id: "other"))
        let json: [String: Any] = [
            "secondaryResults": [
                "results": [
                    ["compactVideoRenderer": item], ["compactVideoRenderer": other], ["compactVideoRenderer": item],
                ]
            ]
        ]
        #expect(InnerTubeAPI().parseRelatedVideos(from: json).map(\.id) == ["same", "other"])
    }

    @Test("Shorts shelves are not related videos")
    func relatedSkipsShortsShelf() throws {
        let short = try #require(Self.fixture("shortsLockupViewModel", id: "short"))
        let json: [String: Any] = [
            "secondaryResults": ["results": [["reelShelfRenderer": ["items": [["shortsLockupViewModel": short]]]]]]
        ]
        #expect(InnerTubeAPI().parseRelatedVideos(from: json).isEmpty)
    }
}
