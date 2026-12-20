import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Feedback token from the watch page")
struct FeedbackTokenParsingTests {

    private func menu(_ token: String) -> [String: Any] {
        [
            "menuServiceItemRenderer": [
                "icon": ["iconType": "NOT_INTERESTED"],
                "serviceEndpoint": ["feedbackEndpoint": ["feedbackToken": token]],
            ]
        ]
    }

    private func page(_ parts: [String: Any]) -> [String: Any] {
        ["contents": ["twoColumnWatchNextResults": parts]]
    }

    @Test("is the video's own, never a related video's")
    func ownTokenOnly() {
        let api = InnerTubeAPI()
        let related = ["secondaryResults": menu("related")]
        #expect(api.parseFeedbackToken(iconType: "NOT_INTERESTED", from: page(related)) == nil)

        let both = related.merging(["results": menu("own")]) { $1 }
        #expect(api.parseFeedbackToken(iconType: "NOT_INTERESTED", from: page(both)) == "own")
    }
}
