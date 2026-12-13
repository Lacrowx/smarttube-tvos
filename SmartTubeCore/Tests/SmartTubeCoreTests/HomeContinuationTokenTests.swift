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
    func feedTokenWins() async {
        let response: [String: Any] = [
            "contents": [
                "sectionListRenderer": [
                    "continuations": continuation("FEED-PAGE-2"),
                    "contents": [shelf("SHELF-A-MORE"), shelf("SHELF-B-MORE")],
                ]
            ]
        ]
        let rows = await InnerTubeAPI().parseVideoGroupRowsForTesting(response)
        #expect(rows.last(where: { $0.nextPageToken != nil })?.nextPageToken == "FEED-PAGE-2")
    }

    @Test("on a continuation page the feed's next token wins too")
    func continuationPageFeedTokenWins() async {
        let response: [String: Any] = [
            "continuationContents": [
                "sectionListContinuation": [
                    "continuations": continuation("FEED-PAGE-3"),
                    "contents": [shelf("SHELF-C-MORE")],
                ]
            ]
        ]
        let rows = await InnerTubeAPI().parseVideoGroupRowsForTesting(response)
        #expect(rows.last(where: { $0.nextPageToken != nil })?.nextPageToken == "FEED-PAGE-3")
    }

    @Test("without a feed token a shelf's token is still used")
    func shelfTokenAsFallback() async {
        let response: [String: Any] = [
            "contents": ["sectionListRenderer": ["contents": [shelf("SHELF-ONLY")]]]
        ]
        let rows = await InnerTubeAPI().parseVideoGroupRowsForTesting(response)
        #expect(rows.last(where: { $0.nextPageToken != nil })?.nextPageToken == "SHELF-ONLY")
    }
}
