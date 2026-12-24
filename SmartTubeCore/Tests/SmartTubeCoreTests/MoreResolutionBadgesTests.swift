import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - MoreResolutionBadgesTests
//
// Settings › Home & Feeds › More 4K Badges: related videos come from the account's list, which marks
// 4K and 8K.

@Suite("More 4K Badges")
@MainActor
struct MoreResolutionBadgesTests {
    private func video(_ id: String, badges: [String] = []) -> Video {
        Video(id: id, title: id, channelTitle: "channel of \(id)", badges: badges)
    }

    private func settle(until condition: () -> Bool) async {
        for _ in 0..<2_000 where !condition() { await Task.yield() }
    }

    private func mock() -> MockInnerTubeAPI {
        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("sub")])
        mock.historyResult = VideoGroup(title: "History", videos: [video("watched")])
        mock.homeRowsResult = [VideoGroup(title: "Home", videos: [video("rec")])]
        mock.relatedResults = ["watched": [video("unmarked")]]
        mock.accountRelatedResults = ["watched": [video("marked", badges: ["4K"])]]
        return mock
    }

    private func recommended(_ vm: TVHomeFeedViewModel) -> [Video] {
        vm.feed.rows.first { $0.kind == .recommended }?.videos ?? []
    }

    private func home() -> TVHomeFeedViewModel {
        let vm = TVHomeFeedViewModel(api: mock(), localHistory: { [] })
        vm.showFeatured = false
        return vm
    }

    // MARK: The answer

    private func tile(_ id: String) -> [String: Any] {
        let lines: [[[String: Any]]] = [
            [["text": ["simpleText": "Channel"]]], [["badge": ["metadataBadgeRenderer": ["label": "4K"]]]],
        ]
        let items = lines.map { line in ["lineRenderer": ["items": line.map { ["lineItemRenderer": $0] }]] }
        return [
            "tileRenderer": [
                "contentType": "TILE_CONTENT_TYPE_VIDEO", "contentId": id,
                "metadata": ["tileMetadataRenderer": ["lines": items]],
            ]
        ]
    }

    @Test("The account's list is the rows below the TV player, not what else the answer holds")
    func parsesRows() {
        let page: [String: Any] = [
            "pivot": ["sectionListRenderer": ["contents": [tile("related0001")]]],
            "autoplay": ["items": [tile("autoplay001")]],
        ]
        let videos = InnerTubeAPI().parseAccountRelatedVideos(from: [
            "contents": ["singleColumnWatchNextResults": page], "engagementPanels": [tile("panel000001")],
        ])
        #expect(videos.map(\.id) == ["related0001"])
        #expect(videos.map(\.resolutionBadge) == ["4K"])
    }

    @Test("Without an account's list, the setting changes nothing")
    func fallsBack() {
        let signedOut = NextInfo(relatedVideos: [video("unmarked")], likeStatus: .none, chapters: [])
        var empty = signedOut
        empty.accountRelatedVideos = []
        #expect(signedOut.relatedVideos(moreResolutionBadges: true).map(\.id) == ["unmarked"])
        #expect(empty.relatedVideos(moreResolutionBadges: true).map(\.id) == ["unmarked"])
    }

    // MARK: Home

    @Test("Off, Home's picks after the watch history come from the usual list")
    func turnedOff() async {
        let vm = home()
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { recommended(vm).count == 2 }
        #expect(recommended(vm).map(\.id) == ["rec", "unmarked"])
    }

    @Test("Turned on, Home loads again and its picks have their badges")
    func turnedOn() async {
        let vm = home()
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { recommended(vm).count == 2 }
        vm.moreResolutionBadges = true
        await settle { recommended(vm).contains { $0.id == "marked" } }
        #expect(recommended(vm).map(\.id) == ["rec", "marked"])
        #expect(recommended(vm).map(\.resolutionBadge) == [nil, "4K"])
    }
}
