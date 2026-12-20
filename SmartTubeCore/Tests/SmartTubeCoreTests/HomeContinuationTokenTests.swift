import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - HomeContinuationTokenTests
//
// The signed-in (TV client) Home feed is a section list of shelves. The section list's
// continuation pages the feed; each shelf's horizontal list may carry its own continuation,
// which only pages that shelf sideways. The feed's token must win.

@Suite("Home feed continuation token")
struct HomeContinuationTokenTests {

    private func continuation(_ token: String) -> [[String: Any]] {
        [["nextContinuationData": ["continuation": token]]]
    }

    private func shelf(_ token: String) -> [String: Any] {
        [
            "shelfRenderer": [
                "content": [
                    "horizontalListRenderer": ["items": [[String: Any]](), "continuations": continuation(token)]
                ]
            ]
        ]
    }

    @Test("a shelf's own continuation does not replace the feed's")
    func feedTokenWins() {
        let response: [String: Any] = [
            "contents": [
                "sectionListRenderer": [
                    "continuations": continuation("FEED-PAGE-2"),
                    "contents": [shelf("SHELF-A-MORE"), shelf("SHELF-B-MORE")],
                ]
            ]
        ]
        let rows = InnerTubeAPI().parseVideoGroupRowsForTesting(response)
        #expect(rows.last(where: { $0.nextPageToken != nil })?.nextPageToken == "FEED-PAGE-2")
    }

    @Test("on a continuation page the feed's next token wins too")
    func continuationPageFeedTokenWins() {
        let response: [String: Any] = [
            "continuationContents": [
                "sectionListContinuation": [
                    "continuations": continuation("FEED-PAGE-3"),
                    "contents": [shelf("SHELF-C-MORE")],
                ]
            ]
        ]
        let rows = InnerTubeAPI().parseVideoGroupRowsForTesting(response)
        #expect(rows.last(where: { $0.nextPageToken != nil })?.nextPageToken == "FEED-PAGE-3")
    }

    @Test("a grid inside a shelf pages that shelf, not the feed")
    func gridInShelf() throws {
        let grid: [String: Any] = ["items": [[String: Any]](), "continuations": continuation("SHELF-GRID-MORE")]
        let response: [String: Any] = [
            "contents": [
                "sectionListRenderer": [
                    "continuations": continuation("FEED-PAGE-2"),
                    "contents": [["shelfRenderer": ["content": ["gridRenderer": grid]]]],
                ]
            ]
        ]
        #expect(try InnerTubeAPI().parseVideoGroupForTesting(response, title: nil).nextPageToken == "FEED-PAGE-2")
    }

    @Test("a token on a wrapper around the section list is not the feed's")
    func wrapperTokenIgnored() throws {
        let sections: [String: Any] = ["contents": [[String: Any]]()]
        let tab: [String: Any] = [
            "content": ["sectionListRenderer": sections], "continuations": continuation("TAB-RELOAD"),
        ]
        let response: [String: Any] = ["contents": ["tvBrowseRenderer": ["content": ["tabRenderer": tab]]]]
        #expect(try InnerTubeAPI().parseVideoGroupForTesting(response, title: nil).nextPageToken == nil)
    }

    @Test("without a feed token a shelf's token is still used")
    func shelfTokenAsFallback() {
        let response: [String: Any] = [
            "contents": ["sectionListRenderer": ["contents": [shelf("SHELF-ONLY")]]]
        ]
        let rows = InnerTubeAPI().parseVideoGroupRowsForTesting(response)
        #expect(rows.last(where: { $0.nextPageToken != nil })?.nextPageToken == "SHELF-ONLY")
    }
    @Test("Home's shelves and the flat feed take the token from the same places")
    func sameRuleForBothParsers() throws {
        let shelf: [String: Any] = [
            "richShelfRenderer": ["contents": [["videoRenderer": ["videoId": "v"]], continuationItem("SHELF-MORE")]]
        ]
        let asNeighbour: [String: Any] = ["gridRenderer": ["continuations": continuation("FEED"), "items": [shelf]]]
        let asLastItem: [String: Any] = ["richGridRenderer": ["contents": [shelf, continuationItem("FEED")]]]

        for response in [asNeighbour, asLastItem] {
            #expect(InnerTubeAPI().parseVideoGroupRowsForTesting(response).last?.nextPageToken == "FEED")
            #expect(try InnerTubeAPI().parseVideoGroupForTesting(response, title: nil).nextPageToken == "FEED")
        }
    }

    private func continuationItem(_ token: String) -> [String: Any] {
        ["continuationItemRenderer": ["continuationEndpoint": ["continuationCommand": ["token": token]]]]
    }
}
