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
    case topic(String, order: HomeTopicOrder, period: HomeTopicPeriod = .month)

    public var id: String {
        switch self {
        case .builtIn(let kind): return kind.rawValue
        case .channel(let id, _): return "channel.\(id)"
        case .playlist(let id, _): return "playlist.\(id)"
        case .topic(let query, let order, let period):
            // The last month was the only period once: its rows keep their IDs.
            let suffix = order == .liveNow || period == .month ? "" : "-\(period.rawValue)"
            return "topic.\(order.rawValue)\(suffix).\(query.lowercased())"
        }
    }

    public var kind: HomeRowKind? {
        if case .builtIn(let kind) = self { return kind }
        return nil
    }
}

extension HomeRowSource {
    /// By hand, as the synthesized one needs every value: a topic saved before it had a period has none.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.topic) {
            let topic = try container.nestedContainer(keyedBy: TopicCodingKeys.self, forKey: .topic)
            self = .topic(
                try topic.decode(String.self, forKey: ._0),
                order: try topic.decode(HomeTopicOrder.self, forKey: .order),
                period: try topic.decodeIfPresent(HomeTopicPeriod.self, forKey: .period) ?? .month)
        } else if container.contains(.channel) {
            let channel = try container.nestedContainer(keyedBy: ChannelCodingKeys.self, forKey: .channel)
            self = .channel(
                id: try channel.decode(String.self, forKey: .id), title: try channel.decode(String.self, forKey: .title)
            )
        } else if container.contains(.playlist) {
            let playlist = try container.nestedContainer(keyedBy: PlaylistCodingKeys.self, forKey: .playlist)
            self = .playlist(
                id: try playlist.decode(String.self, forKey: .id),
                title: try playlist.decode(String.self, forKey: .title))
        } else {
            let builtIn = try container.nestedContainer(keyedBy: BuiltInCodingKeys.self, forKey: .builtIn)
            self = .builtIn(try builtIn.decode(HomeRowKind.self, forKey: ._0))
        }
    }
}

/// Which videos a topic's row shows. YouTube's search can't sort by date, so the newest and the most
/// viewed are those of a `HomeTopicPeriod`, and the newest are sorted here.
public enum HomeTopicOrder: String, Codable, CaseIterable, Sendable {
    case newest, mostViewed, liveNow

    func filter(_ period: HomeTopicPeriod) -> SearchFilter {
        if self == .liveNow { return SearchFilter(type: .live) }
        var filter = SearchFilter()
        filter.type = .video
        filter.uploadDate = period.uploadDate
        if self == .mostViewed { filter.sortOrder = .viewCount }
        return filter
    }
}

/// How old the videos of a topic's row may be. Live streams have no age.
public enum HomeTopicPeriod: String, Codable, CaseIterable, Sendable {
    case week, month, year

    var uploadDate: SearchFilter.UploadDate {
        switch self {
        case .week: return .thisWeek
        case .month: return .thisMonth
        case .year: return .thisYear
        }
    }
}

// MARK: - HomeLayout

/// The rows of tvOS Home in the viewer's order (Settings › Interface › Home Layout).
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

    /// Changes what one of the viewer's own rows shows and its name. It stays in the Top Shelf.
    public mutating func editOnHome(_ source: HomeRowSource, to newSource: HomeRowSource, name: String) {
        tvHomeLayout.edit(source, to: newSource, name: name)
        tvTopShelf.replace(source, with: newSource)
    }
}
