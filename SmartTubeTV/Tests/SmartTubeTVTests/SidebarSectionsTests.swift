import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Sidebar sections")
@MainActor
struct SidebarSectionsTests {
    private let video = SidebarEntry.video(id: "v1", title: "A Video")
    private let channel = SidebarEntry.channel(id: "UC1", title: "One")

    @Test("The sidebar shows the entries that are on, in the viewer's order")
    func sections() {
        var layout = SidebarLayout()
        layout.add(channel)
        layout.move(channel, toPlaceOf: .builtIn(.search))
        layout.setOn(false, for: .builtIn(.history))
        #expect(
            AppSection.sidebar(layout) == [
                .home, .channel(id: "UC1", title: "One"), .search, .library(.subscriptions), .library(.playlists),
                .library(.channels), .live,
            ])
    }

    @Test("Grouped, the pinned entries come under their heading, below the app's pages; mixed, in one list")
    func pinnedGroup() {
        var settings = AppSettings()
        settings.setInSidebar(true, channel)
        settings.setInSidebar(true, video)
        settings.tvSidebarLayout.setOn(false, for: video)
        let grouped = AppSection.sidebar(settings)
        #expect(
            grouped.entries == [
                .home, .search, .library(.subscriptions), .library(.history), .library(.playlists), .library(.channels),
                .live,
            ])
        #expect(grouped.pinned == [.channel(id: "UC1", title: "One")])

        settings.tvSidebarGroupsPinned = false
        settings.moveInSidebar(channel, toPlaceOf: .builtIn(.home))
        let mixed = AppSection.sidebar(settings)
        #expect(mixed.entries.prefix(2) == [.channel(id: "UC1", title: "One"), .home])
        #expect(mixed.pinned.isEmpty)
    }

    @Test("A page unpinned while it is open keeps its place in the sidebar until another is picked")
    func openPageStays() {
        let playlist = SidebarEntry.playlist(id: "PL1", title: "Two")
        var settings = AppSettings()
        settings.setInSidebar(true, channel)
        settings.setInSidebar(true, playlist)
        let shown = AppSection.sidebar(settings)
        settings.setInSidebar(false, channel)
        let open = AppSection.channel(id: "UC1", title: "One")
        #expect(
            AppSection.sidebar(settings).keeping(open, from: shown).pinned == [
                open, .playlist(id: "PL1", title: "Two"),
            ])
        #expect(AppSection.sidebar(settings).keeping(.home, from: shown).pinned == [.playlist(id: "PL1", title: "Two")])
    }

    @Test("Mixed in, the unpinned page keeps its place among the app's pages")
    func openPageStaysMixedIn() {
        var settings = AppSettings()
        settings.tvSidebarGroupsPinned = false
        settings.setInSidebar(true, channel)
        settings.moveInSidebar(channel, toPlaceOf: .builtIn(.search))
        let shown = AppSection.sidebar(settings)
        settings.setInSidebar(false, channel)
        #expect(
            AppSection.sidebar(settings).keeping(.channel(id: "UC1", title: "One"), from: shown).entries.prefix(3) == [
                .home, .channel(id: "UC1", title: "One"), .search,
            ])
    }

    @Test("The app opens on the top entry that has a page: a pinned video only plays")
    func opensOnTopPage() {
        var layout = SidebarLayout()
        layout.add(video)
        layout.move(video, toPlaceOf: .builtIn(.home))
        layout.move(.builtIn(.subscriptions), toPlaceOf: .builtIn(.home))
        #expect(AppSection.open(nil, in: AppSection.sidebar(layout)) == .library(.subscriptions))
    }

    @Test("A picked section stays open while it is in the sidebar; then the top one opens")
    func pickedSection() {
        var layout = SidebarLayout()
        #expect(AppSection.open(.search, in: AppSection.sidebar(layout)) == .search)
        layout.setOn(false, for: .builtIn(.search))
        #expect(AppSection.open(.search, in: AppSection.sidebar(layout)) == .home)
        #expect(AppSection.open(.settings, in: AppSection.sidebar(layout)) == .settings)
    }

    @Test("With every entry off only Settings is left, and it opens")
    func onlySettings() {
        var layout = SidebarLayout()
        for row in layout.rows { layout.setOn(false, for: row.source) }
        #expect(AppSection.open(nil, in: AppSection.sidebar(layout)) == .settings)
    }

    @Test("A page unpinned while it is open and pinned again under a changed name is one entry, still open")
    func renamedOpenPage() {
        var settings = AppSettings()
        settings.setInSidebar(true, channel)
        let shown = AppSection.sidebar(settings)
        settings.setInSidebar(false, channel)
        settings.setInSidebar(true, .channel(id: "UC1", title: "New Name"))
        let open = AppSection.channel(id: "UC1", title: "One")

        let sidebar = AppSection.sidebar(settings).keeping(open, from: shown)
        #expect(sidebar.pinned.map(\.title) == ["New Name"])
        #expect(AppSection.open(open, in: sidebar.all).title == "One")
    }
}
