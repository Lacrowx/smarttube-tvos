import Foundation

// MARK: - VideoPaging
//
// Shared by the paged lists (Channel, Playlist). A list asks for its next page when its last
// shown card appears; a page whose videos are all hidden (Hide Shorts) adds no card, so the
// list fetches on by itself, up to `maxHiddenPagesInARow` such pages.

enum VideoPaging {
    static let maxHiddenPagesInARow = 5
}

extension Array where Element == Video {
    /// Appends the videos not already in the list, keeping the first of each (a later page
    /// can repeat one, and SwiftUI lists need unique IDs).
    mutating func appendNew(_ videos: [Video]) {
        var seen = Set(map(\.id))
        append(contentsOf: videos.filter { seen.insert($0.id).inserted })
    }
}
