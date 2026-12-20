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

/// Which videos a topic's row shows. YouTube's search can't sort by date, so both look at the last
/// month's videos only, and the newest are sorted here.
public enum HomeTopicOrder: String, Codable, CaseIterable, Sendable {
    case newest, mostViewed

    var filter: SearchFilter {
        var filter = SearchFilter()
        filter.type = .video
        filter.uploadDate = .thisMonth
        if self == .mostViewed { filter.sortOrder = .viewCount }
        return filter
    }
}

// MARK: - HomeLayout

/// The rows of tvOS Home in the viewer's order (Settings › Home & Feeds › Home Layout). Every row of
/// the app is always in it, turned on or off; the viewer's own rows can be removed.
public struct HomeLayout: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Identifiable, Sendable {
        public let source: HomeRowSource
        public fileprivate(set) var isOn = true
        public var id: String { source.id }
    }

    public private(set) var rows: [Row]

    /// The app's rows in their default order, `builtInRows` turned on. Shorts always are:
    /// the settings this reads had no switch for their row.
    public init(builtInRows: Set<HomeRowKind> = Set(HomeRowKind.allCases)) {
        rows = HomeRowKind.allCases.map {
            Row(source: .builtIn($0), isOn: $0 == .shorts || builtInRows.contains($0))
        }
    }

    // MARK: Codable

    private struct DecodedRow: Decodable {
        let row: Row?
        init(from decoder: any Decoder) { row = try? Row(from: decoder) }
    }

    /// Skips rows this version doesn't know and adds the app's rows that are missing, so a layout
    /// saved by another version keeps the rest of the choice.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var seen = Set<String>()
        rows = try container.decode([DecodedRow].self, forKey: .rows).compactMap(\.row)
            .filter { seen.insert($0.id).inserted }
        for kind in HomeRowKind.allCases { add(.builtIn(kind)) }
    }

    // MARK: Changes

    public func contains(_ source: HomeRowSource) -> Bool {
        rows.contains { $0.id == source.id }
    }

    /// Adds a row at the end, but above Recommended for You when that is last: its grid has no end
    /// to scroll to.
    public mutating func add(_ source: HomeRowSource) {
        guard !contains(source) else { return }
        let endsWithRecommended = rows.last?.source == .builtIn(.recommended)
        rows.insert(Row(source: source), at: endsWithRecommended ? rows.count - 1 : rows.count)
    }

    /// Adds a row, or turns it on when it is there already.
    public mutating func show(_ source: HomeRowSource) {
        add(source)
        setOn(true, for: source)
    }

    /// Removes one of the viewer's own rows.
    public mutating func remove(_ source: HomeRowSource) {
        guard source.kind == nil else { return }
        rows.removeAll { $0.id == source.id }
    }

    public mutating func setOn(_ isOn: Bool, for source: HomeRowSource) {
        guard let index = rows.firstIndex(where: { $0.id == source.id }) else { return }
        rows[index].isOn = isOn
    }

    /// Moves a row to where `other` is now; the rows between them make room.
    public mutating func move(_ source: HomeRowSource, toPlaceOf other: HomeRowSource) {
        guard let from = rows.firstIndex(where: { $0.id == source.id }),
            let to = rows.firstIndex(where: { $0.id == other.id })
        else { return }
        rows.insert(rows.remove(at: from), at: to)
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
        tvHomeLayout.rows.contains { $0.id == source.id && $0.isOn }
    }

    /// Adds one of the viewer's own rows to Home (turning it on when it is there already) or
    /// removes it.
    public mutating func setOnHome(_ isOnHome: Bool, _ source: HomeRowSource) {
        if isOnHome { tvHomeLayout.show(source) } else { tvHomeLayout.remove(source) }
    }
}
