import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Live chat")
struct LiveChatTests {

    private func page(_ actions: [[String: Any]], next: [String: Any] = [:]) -> LiveChatPage {
        InnerTubeAPI.parseLiveChat(from: [
            "continuationContents": ["liveChatContinuation": ["continuations": [next], "actions": actions]]
        ])
    }

    private func message(
        _ more: [String: Any], as kind: String = "liveChatTextMessageRenderer", id: String = "m1"
    ) -> [String: Any] {
        let message: [String: Any] = ["id": id, "authorName": ["simpleText": "@author"]]
        return ["addChatItemAction": ["item": [kind: message.merging(more) { $1 }]]]
    }

    private func watchPage(isReplay: Bool) -> [String: Any] {
        let chat: [String: Any] = [
            "isReplay": isReplay, "continuations": [["reloadContinuationData": ["continuation": "first"]]],
        ]
        return ["contents": ["twoColumnWatchNextResults": ["conversationBar": ["liveChatRenderer": chat]]]]
    }

    @Test("A running stream's chat has a token, a recording's replay and a plain video have none")
    func token() {
        #expect(InnerTubeAPI.parseLiveChatToken(from: watchPage(isReplay: false)) == "first")
        #expect(InnerTubeAPI.parseLiveChatToken(from: watchPage(isReplay: true)) == nil)
        #expect(InnerTubeAPI.parseLiveChatToken(from: [:]) == nil)
    }

    @Test("A message keeps its text, Unicode's emoji and the channel's own in order")
    func parts() throws {
        let runs: [[String: Any]] = [
            ["text": "Hi "], ["emoji": ["emojiId": "😀", "image": ["thumbnails": [["url": "https://e.example/1"]]]]],
            [
                "emoji": [
                    "emojiId": "UC/abc", "isCustomEmoji": true, "shortcuts": [":wave:"],
                    "image": ["thumbnails": [["url": "https://e.example/wave"]]],
                ]
            ],
        ]
        let wave = try #require(URL(string: "https://e.example/wave"))
        let messages = page([message(["message": ["runs": runs]])]).messages
        #expect(messages.map(\.parts) == [[.text("Hi "), .text("😀"), .emoji(name: ":wave:", imageURL: wave)]])
        #expect(messages.first?.author == "@author")
    }

    @Test("Paid messages and stickers have their amount, a new member the welcome line")
    func paidAndMember() throws {
        let image = try #require(URL(string: "https://e.example/large"))
        let sticker = ["thumbnails": [["url": "//e.example/small"], ["url": "//e.example/large"]]]
        let messages = page([
            message(
                ["purchaseAmountText": ["simpleText": "¥200"], "sticker": sticker], as: "liveChatPaidStickerRenderer",
                id: "m0"),
            message(["purchaseAmountText": ["simpleText": "€5.00"]], as: "liveChatPaidMessageRenderer"),
            message(["headerSubtext": ["simpleText": "Welcome!"]], as: "liveChatMembershipItemRenderer", id: "m2"),
        ]).messages
        #expect(messages.map(\.amount) == ["¥200", "€5.00", nil])
        #expect(messages.map(\.parts) == [[.emoji(name: "", imageURL: image)], [], [.text("Welcome!")]])
    }

    @Test(
        "The badge says who writes",
        arguments: [
            (["icon": ["iconType": "OWNER"]], LiveChatMessage.Role.owner),
            (["icon": ["iconType": "MODERATOR"]], .moderator), (["customThumbnail": ["thumbnails": ""]], .member),
            (["icon": ["iconType": "VERIFIED"]], nil),
        ] as [([String: [String: String]], LiveChatMessage.Role?)])
    func role(badge: [String: [String: String]], expected: LiveChatMessage.Role?) {
        let badges = [["liveChatAuthorBadgeRenderer": badge]]
        #expect(page([message(["authorBadges": badges])]).messages.first?.role == expected)
    }

    @Test("Messages a moderator took back are named")
    func removals() {
        let page = page([
            ["removeChatItemAction": ["targetItemId": "m1"]],
            ["removeChatItemByAuthorAction": ["externalChannelId": "UCspam"]],
        ])
        #expect(page.removedMessageIds == ["m1"])
        #expect(page.removedAuthorChannelIds == ["UCspam"])
    }

    @Test("The next request waits as long as YouTube says; without a token the chat has ended")
    func next() {
        let running = page([], next: ["invalidationContinuationData": ["continuation": "c2", "timeoutMs": 10000]])
        #expect(running.continuation == "c2")
        #expect(running.delay == .seconds(10))
        #expect(page([]).continuation == nil)
    }
}
