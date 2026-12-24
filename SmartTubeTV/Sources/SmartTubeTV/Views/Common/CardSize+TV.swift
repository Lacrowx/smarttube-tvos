import SmartTubeCore
import SwiftUI

// MARK: - CardSize
//
// Settings › Interface › Card Size, for every page: small cards also have smaller text and gaps, and a
// line holds more of them.

extension CardSize {
    var title: LocalizedStringResource {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    /// The width of a card in a row that scrolls sideways.
    var videoWidth: CGFloat {
        switch self {
        case .small: return 260
        case .medium: return 400
        case .large: return 520
        }
    }

    var shortsWidth: CGFloat { videoWidth / 2 }

    /// In a grid, where a line has to fit the page.
    var shortsGridWidth: CGFloat {
        switch self {
        case .small: return 150
        case .medium: return 200
        case .large: return 240
        }
    }

    /// The gap between cards and between lines of them.
    var spacing: CGFloat { self == .small ? 24 : videoGridRowSpacing }

    /// How many cards fit on a line that has room for `count` medium ones.
    func columns(_ count: Int) -> Int {
        switch self {
        case .small: return count + 2
        case .medium: return count
        case .large: return count - 1
        }
    }

    var rowTitleFont: Font { self == .small ? .headline : .title3.weight(.semibold) }
    var titleFont: Font { (self == .small ? Font.caption2 : .subheadline).weight(.medium) }
    var detailFont: Font { self == .small ? .caption2 : .caption }
}

extension EnvironmentValues {
    @Entry var cardSize = CardSize.medium
}
