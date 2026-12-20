import SmartTubeCore
import SwiftUI

// MARK: - CardDensity
//
// Settings › Thumbnails › Compact: everything about a card gets smaller together (its picture, its text
// and the gaps around it), and a line holds more of them.

enum CardDensity {
    case regular, compact

    init(_ settings: AppSettings) {
        self = settings.compactThumbnails ? .compact : .regular
    }

    /// A card's width next to a regular card's.
    var scale: CGFloat { self == .compact ? 0.65 : 1 }
    /// The gap between cards and between lines of them.
    var spacing: CGFloat { self == .compact ? 24 : videoGridRowSpacing }
    var shortsWidth: CGFloat { self == .compact ? 150 : 200 }

    /// How many cards fit on a line that has room for `count` regular ones.
    func columns(_ count: Int) -> Int { self == .compact ? count + 2 : count }

    var rowTitleFont: Font { self == .compact ? .headline : .title3.weight(.semibold) }
    var titleFont: Font { (self == .compact ? Font.caption2 : .subheadline).weight(.medium) }
    var detailFont: Font { self == .compact ? .caption2 : .caption }
}

extension EnvironmentValues {
    @Entry var cardDensity = CardDensity.regular
}
