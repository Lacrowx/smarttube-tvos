import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - HomeRowsGridAndShelfTests
//
// Signed-out Home is a rich grid: video items with shelves (Shorts, topics) between them.
// The grid's own items must survive next to the shelves, shelves may hold lockups, and a
// continuation inside a shelf or section pages only that shelf, never the feed.

@Suite("Home rows: grid items, shelf lockups and the feed's continuation")
struct HomeRowsGridAndShelfTests {

    private func video(_ id: String) -> String {
        #"{"richItemRenderer": {"content": {"videoRenderer": {"videoId": "\#(id)", "title": {"simpleText": "T"}}}}}"#
    }

    private func lockup(_ id: String) -> String {
        #"""
        {"richItemRenderer": {"content": {"lockupViewModel": {
          "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
          "rendererContext": {"commandContext": {"onTap": {"innertubeCommand": {"watchEndpoint": {"videoId": "\#(id)"}}}}},
          "contentImage": {"thumbnailViewModel": {"image": {"thumbnails": []}}}}}}}
        """#
    }

    private func shortsLockup(_ id: String) -> String {
        #"{"shortsLockupViewModel": {"onTap": {"innertubeCommand": {"reelWatchEndpoint": {"videoId": "\#(id)"}}}}}"#
    }

    private func continuation(_ token: String) -> String {
        #"{"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "\#(token)"}}}}"#
    }

    private func richShelf(_ title: String, _ items: [String]) -> String {
        #"""
        {"richSectionRenderer": {"content": {"richShelfRenderer": {
          "title": {"simpleText": "\#(title)"}, "contents": [\#(items.joined(separator: ","))]}}}}
        """#
    }

    private func json(_ text: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func homeRows(_ gridContents: [String]) async throws -> [VideoGroup] {
        let response = try json(
            #"{"contents": {"richGridRenderer": {"contents": [\#(gridContents.joined(separator: ","))]}}}"#)
        return await InnerTubeAPI().parseVideoGroupRowsForTesting(response)
    }

    private func flatGroup(_ contents: [String]) async throws -> VideoGroup {
        let response = try json(
            #"{"contents": {"sectionListRenderer": {"contents": [\#(contents.joined(separator: ","))]}}}"#)
        return try await InnerTubeAPI().parseVideoGroupForTesting(response, title: nil)
    }

    @Test("grid items are kept as the first row next to the shelves")
    func gridItemsKeptAlongsideShelves() async throws {
        let rows = try await homeRows([
            video("grid1"),
            richShelf("Shorts", [#"{"richItemRenderer": {"content": \#(shortsLockup("short1"))}}"#]),
            lockup("grid2"),
            continuation("FEED-2"),
        ])

        #expect(rows.count == 2)
        #expect(rows.first?.videos.map(\.id) == ["grid1", "grid2"])
        #expect(rows.last?.videos.map(\.id) == ["short1"])
        #expect(rows.last?.videos.first?.isShort == true)
        #expect(rows.last?.nextPageToken == "FEED-2")
    }

    @Test("a shelf of lockups becomes a row")
    func lockupShelf() async throws {
        let rows = try await homeRows([richShelf("Because you watched", [lockup("lock1"), lockup("lock2")])])

        #expect(rows.map { $0.videos.map(\.id) } == [["lock1", "lock2"]])
    }

    @Test("a continuation inside a section does not replace the feed's")
    func sectionTokenDoesNotWin() async throws {
        let section =
            #"{"richSectionRenderer": {"content": {"promoShelfRenderer": {"contents": [\#(continuation("SECTION"))]}}}}"#
        let rows = try await homeRows([
            continuation("FEED-2"), richShelf("Topic", [video("s1")]), section,
        ])

        #expect(rows.last(where: { $0.nextPageToken != nil })?.nextPageToken == "FEED-2")
    }

    @Test(
        "flat parse: a shelf's continuation does not replace the feed's, in either order",
        arguments: [true, false])
    func flatFeedTokenWins(feedFirst: Bool) async throws {
        let shelf = #"""
            {"itemSectionRenderer": {"contents": [\#(video("v1")),
              {"reelShelfRenderer": {"items": [\#(shortsLockup("short1")), \#(continuation("SHELF"))]}}]}}
            """#
        let group = try await flatGroup(feedFirst ? [continuation("FEED-2"), shelf] : [shelf, continuation("FEED-2")])

        #expect(group.videos.map(\.id) == ["v1", "short1"])
        #expect(group.nextPageToken == "FEED-2")
    }

    @Test("flat parse: without a feed token the shelf's is used")
    func flatShelfTokenFallback() async throws {
        let shelf = #"{"reelShelfRenderer": {"items": [\#(shortsLockup("short1")), \#(continuation("SHELF"))]}}"#
        let group = try await flatGroup([shelf])

        #expect(group.nextPageToken == "SHELF")
    }
}
