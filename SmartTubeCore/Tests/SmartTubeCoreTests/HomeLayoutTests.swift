import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - HomeLayoutTests

@Suite("Home layout")
struct HomeLayoutTests {

    private let channel = HomeRowSource.channel(id: "UC1", title: "One")
    private let topic = HomeRowSource.topic("Cooking", order: .newest)

    private func ids(_ layout: HomeLayout) -> [String] { layout.rows.map(\.id) }

    @Test("An added row goes above Recommended while that is last, else to the end, and only once")
    func add() {
        var layout = HomeLayout()
        layout.add(channel)
        layout.add(channel)
        #expect(
            ids(layout) == ["continueWatching", "subscriptions", "shorts", "playlists", "channel.UC1", "recommended"])

        layout.move(.builtIn(.recommended), toPlaceOf: .builtIn(.continueWatching))
        layout.add(topic)
        #expect(layout.rows.last?.source == topic)
    }

    @Test("A row moves to where the other one is, in both directions")
    func move() {
        var layout = HomeLayout()
        layout.move(.builtIn(.continueWatching), toPlaceOf: .builtIn(.shorts))
        #expect(ids(layout) == ["subscriptions", "shorts", "continueWatching", "playlists", "recommended"])
        layout.move(.builtIn(.recommended), toPlaceOf: .builtIn(.subscriptions))
        #expect(ids(layout) == ["recommended", "subscriptions", "shorts", "continueWatching", "playlists"])
    }

    @Test("Only the viewer's own rows can be removed")
    func remove() {
        var layout = HomeLayout()
        layout.add(channel)
        layout.remove(channel)
        layout.remove(.builtIn(.playlists))
        #expect(layout == HomeLayout())
    }

    @Test("A layout saved by another version keeps what is known and gets the missing rows")
    func decodesOtherVersions() throws {
        let json = Data(
            """
            {"rows": [
                {"source": {"builtIn": {"_0": "recommended"}}, "isOn": false},
                {"source": {"builtIn": {"_0": "mixes"}}, "isOn": true},
                {"source": {"podcast": {"id": "P1"}}, "isOn": true},
                {"source": {"channel": {"id": "UC1", "title": "One"}}, "isOn": true},
                {"source": {"channel": {"id": "UC1", "title": "One"}}, "isOn": true}
            ]}
            """.utf8)
        let layout = try JSONDecoder().decode(HomeLayout.self, from: json)
        #expect(
            ids(layout) == ["recommended", "channel.UC1", "continueWatching", "subscriptions", "shorts", "playlists"])
        #expect(layout.rows.first?.isOn == false)
    }

    @Test("A topic's live row asks for live streams only, of any age")
    func liveTopic() {
        #expect(HomeTopicOrder.liveNow.filter == SearchFilter(type: .live))
    }

    @Test("A topic's orders are rows of their own; its spelling doesn't make another")
    func topicIDs() {
        var layout = HomeLayout()
        layout.add(topic)
        #expect(layout.contains(.topic("cooking", order: .newest)))
        #expect(!layout.contains(.topic("Cooking", order: .mostViewed)))
    }
}
