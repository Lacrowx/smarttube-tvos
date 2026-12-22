import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - SidebarLayoutTests

@Suite("Sidebar layout")
struct SidebarLayoutTests {

    private let channel = SidebarEntry.channel(id: "UC1", title: "One")
    private let video = SidebarEntry.video(id: "v1", title: "A Video")

    private func ids(_ layout: SidebarLayout) -> [String] { layout.rows.map(\.id) }

    @Test("The sidebar starts with the app's pages in their order, all on")
    func defaults() {
        let layout = AppSettings().tvSidebarLayout
        #expect(ids(layout) == ["home", "search", "subscriptions", "history", "playlists", "channels", "live"])
        #expect(layout.rows.allSatisfy { $0.isOn })
    }

    @Test("A pinned entry goes to the end, once; pinning it again turns it back on")
    func pin() {
        var settings = AppSettings()
        settings.setInSidebar(true, video)
        settings.setInSidebar(true, channel)
        settings.setInSidebar(true, video)
        #expect(
            ids(settings.tvSidebarLayout) == [
                "home", "search", "subscriptions", "history", "playlists", "channels", "live", "video.v1",
                "channel.UC1",
            ])

        settings.tvSidebarLayout.setOn(false, for: video)
        #expect(!settings.isInSidebar(video))
        settings.setInSidebar(true, video)
        #expect(settings.isInSidebar(video))
    }

    @Test("Only pinned entries can be removed; the app's pages can only be turned off")
    func remove() {
        var settings = AppSettings()
        settings.setInSidebar(true, channel)
        settings.setInSidebar(false, channel)
        settings.setInSidebar(false, .builtIn(.history))
        #expect(settings.tvSidebarLayout == SidebarLayout())
    }

    @Test("While the pinned entries are grouped, each moves only among its own group")
    func groupedMoves() {
        var settings = AppSettings()
        #expect(settings.tvSidebarGroupsPinned)
        settings.setInSidebar(true, video)
        settings.setInSidebar(true, channel)
        settings.moveInSidebar(video, toPlaceOf: .builtIn(.channels))
        settings.moveInSidebar(.builtIn(.home), toPlaceOf: channel)
        settings.moveInSidebar(channel, toPlaceOf: video)
        settings.moveInSidebar(.builtIn(.channels), toPlaceOf: .builtIn(.home))
        #expect(
            ids(settings.tvSidebarLayout) == [
                "channels", "home", "search", "subscriptions", "history", "playlists", "live", "channel.UC1",
                "video.v1",
            ])
    }

    @Test("Mixed in, pinned entries move anywhere; grouping them again puts them below, in their order")
    func mixedThenGrouped() {
        var settings = AppSettings()
        settings.setInSidebar(true, video)
        settings.setInSidebar(true, channel)
        settings.tvSidebarGroupsPinned = false
        settings.moveInSidebar(channel, toPlaceOf: .builtIn(.home))
        settings.moveInSidebar(video, toPlaceOf: .builtIn(.search))
        #expect(
            ids(settings.tvSidebarLayout) == [
                "channel.UC1", "home", "video.v1", "search", "subscriptions", "history", "playlists", "channels",
                "live",
            ])

        settings.tvSidebarGroupsPinned = true
        #expect(
            ids(settings.tvSidebarLayout) == [
                "home", "search", "subscriptions", "history", "playlists", "channels", "live", "channel.UC1",
                "video.v1",
            ])
    }

    @Test("A layout saved by another version keeps what is known and gets the missing pages")
    func decodesOtherVersions() throws {
        let json = Data(
            """
            {"rows": [
                {"source": {"builtIn": {"_0": "channels"}}, "isOn": false},
                {"source": {"builtIn": {"_0": "downloads"}}, "isOn": true},
                {"source": {"video": {"id": "v1", "title": "A Video"}}, "isOn": true},
                {"source": {"podcast": {"id": "P1"}}, "isOn": true},
                {"source": {"video": {"id": "v1", "title": "A Video"}}, "isOn": true}
            ]}
            """.utf8)
        let layout = try JSONDecoder().decode(SidebarLayout.self, from: json)
        #expect(
            ids(layout) == ["channels", "video.v1", "home", "search", "subscriptions", "history", "playlists", "live"])
        #expect(layout.rows.first?.isOn == false)
    }

    @Test("Settings saved before the pinned entries could be grouped get them grouped, in their order")
    func olderMixedLayout() throws {
        let json = Data(
            """
            {"tvSidebarLayout": {"rows": [
                {"source": {"builtIn": {"_0": "home"}}, "isOn": true},
                {"source": {"channel": {"id": "UC1", "title": "One"}}, "isOn": true},
                {"source": {"builtIn": {"_0": "search"}}, "isOn": true},
                {"source": {"video": {"id": "v1", "title": "A Video"}}, "isOn": true}
            ]}}
            """.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(settings.tvSidebarGroupsPinned)
        #expect(
            ids(settings.tvSidebarLayout) == [
                "home", "search", "subscriptions", "history", "playlists", "channels", "live", "channel.UC1",
                "video.v1",
            ])
    }

    @Test("Settings saved before the sidebar could be changed get the default sidebar")
    func olderSettings() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"hideShorts": true}"#.utf8))
        #expect(settings.hideShorts)
        #expect(settings.tvSidebarLayout == SidebarLayout())
    }

    @Test("The sidebar's layout is saved with the other settings")
    func roundTrip() throws {
        var settings = AppSettings()
        settings.setInSidebar(true, channel)
        settings.tvSidebarGroupsPinned = false
        settings.tvSidebarLayout.move(channel, toPlaceOf: .builtIn(.home))
        settings.tvSidebarLayout.setOn(false, for: .builtIn(.search))
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(ids(decoded.tvSidebarLayout).prefix(3) == ["channel.UC1", "home", "search"])
        #expect(!decoded.tvSidebarGroupsPinned)
        #expect(!decoded.isInSidebar(.builtIn(.search)))
    }
}
