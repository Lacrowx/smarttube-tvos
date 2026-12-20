import Foundation

// MARK: - VideoPaging
//
// Shared by the paged lists. A grid asks for the next page when one of its last
// `nearEndLines` lines shows, and again when a page only filled up a line that already shows
// (no new line would appear to ask). A page whose videos are all hidden (Hide Shorts) adds no
// card, so the list fetches on by itself, up to `maxHiddenPagesInARow` such pages.

public enum VideoPaging {
    static let maxHiddenPagesInARow = 5
    /// How many lines before the end a grid starts loading the next page.
    public static let nearEndLines = 2

    /// Whether the grid line starting at item `lineStart` is one of the last `nearEndLines`
    /// lines of `itemCount` items laid out `columns` to a line.
    public static func isNearEnd(lineStart: Int, itemCount: Int, columns: Int) -> Bool {
        lineStart + max(columns, 1) * nearEndLines >= itemCount
    }
}

extension Array where Element: Identifiable {
    /// Appends the items not already in the list, keeping the first of each (a later page
    /// can repeat one, and SwiftUI lists need unique IDs).
    mutating func appendNew(_ items: [Element]) {
        var seen = Set(map(\.id))
        append(contentsOf: items.filter { seen.insert($0.id).inserted })
    }
}
