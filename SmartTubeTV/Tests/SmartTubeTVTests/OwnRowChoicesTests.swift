import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Add or Remove Entries")
struct OwnRowChoicesTests {
    @Test("What is in the sidebar comes first, in the sidebar's order, then what is switched off, then the rest")
    func shownFirst() {
        var layout = SidebarLayout()
        layout.add(.channel(id: "D", title: "Delta"))
        layout.add(.channel(id: "E", title: "Echo"))
        layout.add(.channel(id: "B", title: "Bravo"))
        layout.setOn(false, for: .channel(id: "E", title: "Echo"))
        let rows = TVAddOwnRowView<SidebarEntry>.choices(
            layout: layout.rows.filter { !$0.source.isBuiltIn },
            library: [
                .channel(id: "A", title: "Alpha"), .channel(id: "B", title: "Bravo"),
                .channel(id: "C", title: "Charlie"),
            ])
        #expect(rows.map(\.id) == ["channel.D", "channel.B", "channel.E", "channel.A", "channel.C"])
    }
}
