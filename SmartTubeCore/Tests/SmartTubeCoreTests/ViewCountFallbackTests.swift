import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - ViewCountFallbackTests
//
// Lockup cards have no view-count field: the count is read from the metadata lines, which
// also hold the age ("3 days ago"). A plain number counts only next to "views" or "watching".

@Suite("View count from lockup metadata lines")
struct ViewCountFallbackTests {

    private func lockupResponse(metadataLines: [String]) -> [String: Any] {
        let rows: [[String: Any]] =
            [["metadataParts": [["text": ["content": "Channel Name"]]]]]
            + [["metadataParts": metadataLines.map { ["text": ["content": $0]] }]]
        let lockup: [String: Any] = [
            "rendererContext": [
                "commandContext": ["onTap": ["innertubeCommand": ["watchEndpoint": ["videoId": "viewsvid"]]]]
            ],
            "metadata": [
                "lockupMetadataViewModel": [
                    "title": ["content": "Lockup Video"],
                    "metadata": ["contentMetadataViewModel": ["metadataRows": rows]],
                ]
            ],
            "contentImage": [
                "thumbnailViewModel": ["image": ["thumbnails": [["url": "https://i.ytimg.com/vi/viewsvid/hq.jpg"]]]]
            ],
        ]
        return [
            "contents": [
                "sectionListRenderer": [
                    "contents": [["itemSectionRenderer": ["contents": [["lockupViewModel": lockup]]]]]
                ]
            ]
        ]
    }

    private func viewCount(_ lines: [String]) throws -> Int? {
        let group = try InnerTubeAPI().parseVideoGroupForTesting(lockupResponse(metadataLines: lines), title: nil)
        return try #require(group.videos.first).viewCount
    }

    @Test("an age alone is not a view count")
    func ageIsNotAViewCount() async throws {
        #expect(try await viewCount(["3 days ago"]) == nil)
    }

    @Test("a short age (\"5m ago\") is not a count in millions")
    func shortAgeIsNotAViewCount() async throws {
        #expect(try await viewCount(["5m ago"]) == nil)
        #expect(try await viewCount(["No views", "5m ago"]) == nil)
        #expect(try await viewCount(["1.2M", "5m ago"]) == 1_200_000)
    }

    @Test("the views line still gives the count, before or after the age")
    func viewsLineCounts() async throws {
        #expect(try await viewCount(["3 days ago", "1,234 views"]) == 1234)
        #expect(try await viewCount(["1.2K views", "3 days ago"]) == 1200)
        #expect(try await viewCount(["829 watching"]) == 829)
    }
}
