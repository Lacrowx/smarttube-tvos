import Foundation

// MARK: - SidebarEntry

/// One of the app's pages in the tvOS sidebar. Settings is always there, so it isn't one.
public enum SidebarEntryKind: String, CaseIterable, Codable, Sendable {
    case home, search, subscriptions, history, playlists, channels, live
}

/// What an entry of the tvOS sidebar opens: one of the app's pages, or something the viewer pinned.
public enum SidebarEntry: Codable, Hashable, Identifiable, Sendable {
    case builtIn(SidebarEntryKind)
    case channel(id: String, title: String)
    case playlist(id: String, title: String)
    /// Plays the video: it has no page of its own.
    case video(id: String, title: String)

    public var id: String {
        switch self {
        case .builtIn(let kind): return kind.rawValue
        case .channel(let id, _): return "channel.\(id)"
        case .playlist(let id, _): return "playlist.\(id)"
        case .video(let id, _): return "video.\(id)"
        }
    }
}

extension SidebarEntry: RowLayoutSource {
    public static var builtIns: [SidebarEntry] { SidebarEntryKind.allCases.map(Self.builtIn) }
    public var isBuiltIn: Bool {
        if case .builtIn = self { return true }
        return false
    }
}

// MARK: - SidebarLayout

/// The entries of the tvOS sidebar in the viewer's order (Settings › Interface › Sidebar).
public typealias SidebarLayout = RowLayout<SidebarEntry>

extension AppSettings {
    /// Whether the sidebar shows an entry for `entry`.
    public func isInSidebar(_ entry: SidebarEntry) -> Bool {
        tvSidebarLayout.isOn(entry)
    }

    /// Pins a channel, playlist or video to the sidebar (turning it on when it is there already) or
    /// removes it.
    public mutating func setInSidebar(_ isInSidebar: Bool, _ entry: SidebarEntry) {
        if isInSidebar { tvSidebarLayout.show(entry) } else { tvSidebarLayout.remove(entry) }
    }

    /// Moves an entry to where `other` is now; while the pinned entries are grouped, only among its
    /// own group.
    public mutating func moveInSidebar(_ entry: SidebarEntry, toPlaceOf other: SidebarEntry) {
        guard !tvSidebarGroupsPinned || entry.isBuiltIn == other.isBuiltIn else { return }
        tvSidebarLayout.move(entry, toPlaceOf: other)
    }
}
