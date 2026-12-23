import Foundation

// MARK: - TopShelfLayout

/// What the Top Shelf shows (Settings › Interface › Top Shelf): some of Home's rows, in Home's order, or
/// one row mixed from them. Home itself needn't show them.
public struct TopShelfLayout: Codable, Equatable, Sendable {
    public var rows: Set<HomeRowSource.ID> = [
        HomeRowKind.continueWatching.rawValue, HomeRowKind.subscriptions.rawValue,
    ]
    public var isMixed = false
    /// The rows that the mixed row's first, second and third video come from, and so on in turns.
    private var spots = Self.defaultSpots.map(\.id)

    private static let defaultSpots: [HomeRowSource] = [
        .builtIn(.recommended), .builtIn(.continueWatching), .builtIn(.subscriptions),
    ]

    public init() {}

    /// The rows to choose from.
    public static func choices(in home: HomeLayout) -> [HomeRowSource] {
        home.rows.map(\.source).filter(\.fitsTopShelf)
    }

    /// The row of each spot. The spot of a row removed from Home is the app's own again.
    public func spots(in home: HomeLayout) -> [HomeRowSource] {
        let choices = Self.choices(in: home)
        return zip(spots, Self.defaultSpots).map { id, defaultSpot in choices.first { $0.id == id } ?? defaultSpot }
    }

    public mutating func setSpot(_ index: Int, to source: HomeRowSource) {
        spots[index] = source.id
    }

    /// The rows it takes its videos from.
    public func sources(in home: HomeLayout) -> [HomeRowSource] {
        let shown = isMixed ? Set(spots(in: home).map(\.id)) : rows
        return Self.choices(in: home).filter { shown.contains($0.id) }
    }

    /// One of the viewer's rows was edited, which can change its ID.
    mutating func replace(_ source: HomeRowSource, with newSource: HomeRowSource) {
        if rows.remove(source.id) != nil { rows.insert(newSource.id) }
        spots = spots.map { $0 == source.id ? newSource.id : $0 }
    }
}

extension HomeRowSource {
    /// The Top Shelf's items are videos to play, and wide ones: no playlists and no Shorts.
    fileprivate var fitsTopShelf: Bool { self != .builtIn(.playlists) && self != .builtIn(.shorts) }
}

// MARK: - TopShelfRow

public struct TopShelfRow: Equatable, Sendable {
    /// Nil for the mixed row.
    public let source: HomeRowSource?
    public let videos: [Video]
}
