import SmartTubeCore
import SwiftUI

// How tvOS shows what Settings › Interface › Sidebar offers.

extension AppSection {
    /// The sidebar's entries above Settings, in the viewer's order.
    static func sidebar(_ layout: SidebarLayout) -> [AppSection] {
        layout.rows.filter(\.isOn).map { AppSection($0.source) }
    }

    static func sidebar(_ settings: AppSettings) -> SidebarSections {
        let shown = SidebarEntry.shown(in: settings)
        return SidebarSections(entries: shown.entries.map(AppSection.init), pinned: shown.pinned.map(AppSection.init))
    }

    /// The section that is open: the one picked last while it is in the sidebar, else the top one that
    /// has a page.
    static func open(_ picked: AppSection?, in sidebar: [AppSection]) -> AppSection {
        if let picked, picked == .settings || sidebar.contains(picked) { return picked }
        return sidebar.first(where: \.hasPage) ?? .settings
    }

    init(_ entry: SidebarEntry) {
        switch entry {
        case .builtIn(.home): self = .home
        case .builtIn(.search): self = .search
        case .builtIn(.subscriptions): self = .library(.subscriptions)
        case .builtIn(.history): self = .library(.history)
        case .builtIn(.playlists): self = .library(.playlists)
        case .builtIn(.channels): self = .library(.channels)
        case .builtIn(.live): self = .live
        case .channel(let id, let title): self = .channel(id: id, title: title)
        case .playlist(let id, let title): self = .playlist(id: id, title: title)
        case .video(let id, let title): self = .video(id: id, title: title)
        }
    }
}

/// The sidebar's entries above Settings: the app's pages, then the pinned entries under their heading.
struct SidebarSections: Equatable {
    var entries: [AppSection]
    var pinned: [AppSection]

    /// In the order the sidebar shows them.
    var all: [AppSection] { entries + pinned }

    /// These entries, and the open page in its place in the sidebar `shown` before when it is no longer
    /// among them: unpinning a channel on its own page leaves the page open.
    func keeping(_ open: AppSection, from shown: SidebarSections) -> SidebarSections {
        guard !all.contains(open) else { return self }
        if shown.pinned.contains(open) {
            return SidebarSections(entries: entries, pinned: Self.insert(open, into: pinned, at: shown.pinned))
        }
        return SidebarSections(entries: Self.insert(open, into: entries, at: shown.entries), pinned: pinned)
    }

    /// Below the nearest section above it in `shown` that is still there.
    private static func insert(_ open: AppSection, into list: [AppSection], at shown: [AppSection]) -> [AppSection] {
        guard let index = shown.firstIndex(of: open) else { return list }
        let above = shown[..<index].last(where: list.contains).flatMap(list.firstIndex(of:))
        var list = list
        list.insert(open, at: above.map { $0 + 1 } ?? 0)
        return list
    }
}

extension SidebarEntry {
    /// The sidebar's entries above Settings: the app's pages, then the pinned entries under a heading
    /// of their own; all in one list while the viewer mixes them.
    static func shown(in settings: AppSettings) -> (entries: [SidebarEntry], pinned: [SidebarEntry]) {
        let all = settings.tvSidebarLayout.rows.filter(\.isOn).map(\.source)
        guard settings.tvSidebarGroupsPinned else { return (all, []) }
        return (all.filter(\.isBuiltIn), all.filter { !$0.isBuiltIn })
    }
}

extension SidebarEntry: EditableRowSource {
    var title: Text { Text(verbatim: AppSection(self).title) }  // verbatim: localized already, or a name
    var symbol: String { AppSection(self).icon }

    var ownKind: OwnRowKind? {
        switch self {
        case .builtIn: nil
        case .channel: .channel
        case .playlist: .playlist
        case .video: .video
        }
    }

    static var layout: WritableKeyPath<AppSettings, SidebarLayout> { \.tvSidebarLayout }

    static func ownRowsHeading(in settings: AppSettings) -> LocalizedStringKey? {
        settings.tvSidebarGroupsPinned ? "Pinned" : nil
    }

    static var texts: RowLayoutTexts {
        RowLayoutTexts(
            rows: "Entries",
            restingHint: "Select an entry to move it. Press and hold to turn it off. The app opens on the top one.",
            movingHint: "Press up or down to move the entry, then select to put it down.",
            add: "Add to Sidebar", added: "In Sidebar", addSymbol: AppSymbol.addToSidebar,
            addedSymbol: AppSymbol.isInSidebar, addHint: "Add to Sidebar", removeHint: "Remove from Sidebar",
            addButtonID: AccessibilityID.addToSidebarButton,
            otherChannelHint: "To add another channel, open it and select “Add to Sidebar”.",
            otherPlaylistHint: "To add another playlist, open it and select “Add to Sidebar”.")
    }

    static func editorRowID(_ rowID: String) -> String { AccessibilityID.settingsSidebarEntry(rowID) }
}
