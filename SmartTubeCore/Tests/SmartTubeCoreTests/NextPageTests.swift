import Testing

@testable import SmartTubeCore

@Suite("The token of the next page")
struct NextPageTests {
    private func token(_ answer: [String: Any]) -> String? { VideoFeedParser(JSONNode(answer)).nextPage.token }

    private func continuation(_ endpoint: [String: Any]) -> [String: Any] {
        ["continuationItemRenderer": ["continuationEndpoint": endpoint]]
    }

    @Test("it is found among several commands")
    func severalCommands() {
        let endpoint: [String: Any] = [
            "commandExecutorCommand": [
                "commands": [["statisticsCommand": [:]], ["continuationCommand": ["token": "page-2"]]]
            ]
        ]
        #expect(token(["contents": [continuation(endpoint)]]) == "page-2")
    }

    @Test("the token of a panel the page can open is not the feed's")
    func panel() {
        let panel = ["engagementPanel": continuation(["continuationCommand": ["token": "about"]])]
        #expect(token(["header": ["showEngagementPanelEndpoint": panel], "contents": []]) == nil)
    }
}
