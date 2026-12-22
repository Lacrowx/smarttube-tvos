import SmartTubeCore
import SwiftUI

// How tvOS draws what Settings › Home Layout offers: the rows' names and symbols, and the cards' sizes.

extension HomeRowSource {
    /// A channel's, a playlist's and a topic's names are shown as they are, not translated.
    var title: Text {
        switch self {
        case .builtIn(let kind): return Text(LocalizedStringKey(kind.title))
        case .channel(_, let title), .playlist(_, let title): return Text(verbatim: title)  // verbatim: a name
        case .topic(let query, _, _): return Text(verbatim: query)  // verbatim: what the viewer typed
        }
    }

    var symbol: String {
        switch self {
        case .builtIn(.continueWatching): return AppSymbol.clock
        case .builtIn(.subscriptions): return AppSymbol.subscriptions
        case .builtIn(.shorts): return AppSymbol.shorts
        case .builtIn(.playlists), .playlist: return AppSymbol.playlistEmpty
        case .builtIn(.recommended): return AppSymbol.recommended
        case .channel: return AppSymbol.personCircle
        case .topic: return AppSymbol.search
        }
    }
}

extension HomeLayout {
    func title(of source: HomeRowSource) -> Text {
        rows.first { $0.id == source.id }?.title ?? source.title
    }
}

extension HomeTopicPeriod {
    var title: LocalizedStringResource {
        switch self {
        case .week: return "This week"
        case .month: return "This month"
        case .year: return "This year"
        }
    }
}

extension HomeTopicOrder {
    var title: LocalizedStringResource {
        switch self {
        case .newest: return "Newest"
        case .mostViewed: return "Most Viewed"
        case .liveNow: return "Live Now"
        }
    }
}

extension HomeCardSize {
    var title: LocalizedStringResource {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    var videoWidth: CGFloat {
        switch self {
        case .small: return 300
        case .medium: return 400
        case .large: return 520
        }
    }

    var shortsWidth: CGFloat { videoWidth / 2 }
}

extension HomeSeeAllPosition {
    var title: LocalizedStringResource {
        switch self {
        case .start: return "Start of Row"
        case .end: return "End of Row"
        }
    }
}
