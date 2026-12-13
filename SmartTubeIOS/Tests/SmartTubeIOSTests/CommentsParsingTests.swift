import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - CommentsParsingTests

@Suite("Comments parsing")
struct CommentsParsingTests {

    private func entity(_ id: String, likes: String, replies: String) -> [String: Any] {
        [
            "payload": [
                "commentEntityPayload": [
                    "properties": [
                        "commentId": id, "content": ["content": "Text \(id)"], "publishedTime": "2 days ago",
                    ],
                    "author": ["displayName": "@author"],
                    "toolbar": ["likeCountNotliked": likes, "replyCount": replies],
                ]
            ]
        ]
    }

    @Test("Entity comments carry their likes and replies from the toolbar")
    func entityCounts() {
        let json: [String: Any] = [
            "frameworkUpdates": ["entityBatchUpdate": ["mutations": [entity("c1", likes: "110K", replies: "749")]]]
        ]
        let comments = InnerTubeAPI.parseCommentEntities(from: json)
        #expect(comments.map(\.id) == ["c1"])
        #expect(comments.first?.likeCount == "110K")
        #expect(comments.first?.replyCount == "749")
        #expect(comments.first?.publishedTime == "2 days ago")
    }

    @Test(
        "A comment nobody liked or replied to has empty counts",
        arguments: [" ", "", "0", "\u{00A0}"])
    func noLikes(blank: String) {
        let json: [String: Any] = [
            "frameworkUpdates": ["entityBatchUpdate": ["mutations": [entity("c1", likes: blank, replies: blank)]]]
        ]
        let comment = InnerTubeAPI.parseCommentEntities(from: json).first
        #expect(comment?.likeCount.isEmpty == true)
        #expect(comment?.replyCount.isEmpty == true)
    }

    @Test("Counts lose surrounding spaces")
    func trimmedCounts() {
        #expect(InnerTubeAPI.commentCount(" 12 ") == "12")
        #expect(InnerTubeAPI.commentCount(nil).isEmpty)
    }

    @Test("The next page token is the list's last continuation item, not the sort menu's")
    func nextPageToken() {
        let json: [String: Any] = [
            "onResponseReceivedEndpoints": [
                [
                    "reloadContinuationItemsCommand": [
                        "slot": "RELOAD_CONTINUATION_SLOT_HEADER",
                        "continuationItems": [
                            [
                                "continuationItemRenderer": [
                                    "continuationEndpoint": ["continuationCommand": ["token": "sort"]]
                                ]
                            ]
                        ],
                    ]
                ],
                [
                    "reloadContinuationItemsCommand": [
                        "slot": "RELOAD_CONTINUATION_SLOT_BODY",
                        "continuationItems": [
                            ["commentThreadRenderer": [:]],
                            [
                                "continuationItemRenderer": [
                                    "continuationEndpoint": ["continuationCommand": ["token": "page2"]]
                                ]
                            ],
                        ],
                    ]
                ],
            ]
        ]
        #expect(InnerTubeAPI.parseCommentsNextPageToken(from: json) == "page2")
    }

    @Test("The last page has no next token")
    func lastPage() {
        let json: [String: Any] = [
            "onResponseReceivedEndpoints": [
                ["appendContinuationItemsAction": ["continuationItems": [["commentThreadRenderer": [:]]]]]
            ]
        ]
        #expect(InnerTubeAPI.parseCommentsNextPageToken(from: json) == nil)
    }
}
