import Foundation

// MARK: - HomeRowSource

/// What a row of the tvOS Home screen shows: one of the app's own feeds, or something the viewer
/// added.
public enum HomeRowSource: Codable, Hashable, Identifiable, Sendable {
    case builtIn(HomeRowKind)
    /// A channel's newest videos.
    case channel(id: String, title: String)
    case playlist(id: String, title: String)
    /// A search's videos.
    case topic(String, order: HomeTopicOrder)

    public var id: String {
        switch self {
        case .builtIn(let kind): return kind.rawValue
        case .channel(let id, _): return "channel.\(id)"
        case .playlist(let id, _): return "playlist.\(id)"
        case .topic(let query, let order): return "topic.\(order.rawValue).\(query.lowercased())"
        }
    }

    public var kind: HomeRowKind? {
        if case .builtIn(let kind) = self { return kind }
        return nil
    }
}

/// Which videos a topic's row shows. YouTube's search can't sort by date, so the newest and the most
/// viewed are the last month's videos only, and the newest are sorted here.
public enum HomeTopicOrder: String, Codable, CaseIterable, Sendable {
    case newest, mostViewed, liveNow

    var filter: SearchFilter {
        if self == .liveNow { return SearchFilter(type: .live) }
        var filter = SearchFilter()
        filter.type = .video
        filter.uploadDate = .thisMonth
        if self == .mostViewed { filter.sortOrder = .viewCount }
        return filter
    }
}

// MARK: - HomeLayout

/// The rows of tvOS Home in the viewer's order (Settings › Home & Feeds › Home Layout).
public typealias HomeLayout = RowLayout<HomeRowSource>

extension HomeRowSource: RowLayoutSource {
    public static var builtIns: [HomeRowSource] { HomeRowKind.allCases.map(Self.builtIn) }
    public var isBuiltIn: Bool { kind != nil }
    /// Recommended for You's grid has no end to scroll to.
    public var staysLast: Bool { self == .builtIn(.recommended) }
}

extension RowLayout where Source == HomeRowSource {
    /// The app's rows in their default order, `builtInRows` turned on. Shorts always are:
    /// the settings this reads had no switch for their row.
    public init(builtInRows: Set<HomeRowKind>) {
        self.init()
        for kind in HomeRowKind.allCases where kind != .shorts && !builtInRows.contains(kind) {
            setOn(false, for: .builtIn(kind))
        }
    }
}

// MARK: - Look

/// How large the cards of Home's rows are.
public enum HomeCardSize: String, Codable, CaseIterable, Sendable {
    case small, medium, large
}

/// Where a Home row has its See All card.
public enum HomeSeeAllPosition: String, Codable, CaseIterable, Sendable {
    case start, end
}

extension AppSettings {
    /// How many videos a line of Home's Recommended for You grid can have.
    public static let homeGridColumnOptions = Array(3...6)

    /// Whether Home shows a row with `source`.
    public func isOnHome(_ source: HomeRowSource) -> Bool {
        tvHomeLayout.isOn(source)
    }

    /// Adds one of the viewer's own rows to Home (turning it on when it is there already) or
    /// removes it.
    public mutating func setOnHome(_ isOnHome: Bool, _ source: HomeRowSource) {
        if isOnHome { tvHomeLayout.show(source) } else { tvHomeLayout.remove(source) }
    }
}
