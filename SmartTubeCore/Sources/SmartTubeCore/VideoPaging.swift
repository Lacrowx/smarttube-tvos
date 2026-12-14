import Foundation

// MARK: - VideoPaging
//
// Shared by the paged lists (Channel, Playlist). A list asks for its next page when its last
// shown card appears; a page whose videos are all hidden (Hide Shorts) adds no card, so the
// list fetches on by itself, up to `maxHiddenPagesInARow` such pages.

enum VideoPaging {
    static let maxHiddenPagesInARow = 5
}
