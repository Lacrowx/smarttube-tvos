import Foundation

// MARK: - RowLayoutSource

/// What a row of a `RowLayout` shows: one of the app's own, which can only be turned off, or one the
/// viewer added, which can be removed.
public protocol RowLayoutSource: Codable, Hashable, Identifiable, Sendable where ID == String {
    /// The app's own rows in their default order.
    static var builtIns: [Self] { get }
    var isBuiltIn: Bool { get }
    /// Keeps its place at the end when a row is added.
    var staysLast: Bool { get }
}

extension RowLayoutSource {
    public var staysLast: Bool { false }
}

// MARK: - RowLayout

/// Rows in the viewer's order: Home's (`HomeLayout`) or the sidebar's (`SidebarLayout`). Every row of
/// the app is always in it, turned on or off; the viewer's own rows can be removed.
public struct RowLayout<Source: RowLayoutSource>: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Identifiable, Sendable {
        public fileprivate(set) var source: Source
        public fileprivate(set) var isOn = true
        /// What the viewer calls the row; nil for its own title.
        public fileprivate(set) var name: String?
        public var id: String { source.id }
    }

    public private(set) var rows: [Row]

    /// The app's rows in their default order, all turned on.
    public init() {
        rows = Source.builtIns.map { Row(source: $0) }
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
        for source in Source.builtIns { add(source) }
    }

    // MARK: Changes

    public func contains(_ source: Source) -> Bool {
        rows.contains { $0.id == source.id }
    }

    /// Whether the layout shows a row with `source`.
    public func isOn(_ source: Source) -> Bool {
        rows.contains { $0.id == source.id && $0.isOn }
    }

    /// Adds a row at the end, but above a last row that stays last.
    public mutating func add(_ source: Source) {
        guard !contains(source) else { return }
        let endsWithStayingLast = rows.last?.source.staysLast == true
        rows.insert(Row(source: source), at: endsWithStayingLast ? rows.count - 1 : rows.count)
    }

    /// Adds a row, or turns it on when it is there already.
    public mutating func show(_ source: Source) {
        add(source)
        setOn(true, for: source)
    }

    /// Removes one of the viewer's own rows.
    public mutating func remove(_ source: Source) {
        guard !source.isBuiltIn else { return }
        rows.removeAll { $0.id == source.id }
    }

    public mutating func setOn(_ isOn: Bool, for source: Source) {
        guard let index = rows.firstIndex(where: { $0.id == source.id }) else { return }
        rows[index].isOn = isOn
    }

    /// Changes what one of the viewer's own rows shows and its name, which a blank one takes away. It
    /// keeps its place, and a row that showed `newSource` already goes.
    public mutating func edit(_ source: Source, to newSource: Source, name: String) {
        guard !source.isBuiltIn, contains(source) else { return }
        if newSource.id != source.id { remove(newSource) }
        guard let index = rows.firstIndex(where: { $0.id == source.id }) else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        rows[index].source = newSource
        rows[index].name = name.isEmpty ? nil : name
    }

    /// Moves a row to where `other` is now; the rows between them make room.
    public mutating func move(_ source: Source, toPlaceOf other: Source) {
        guard let from = rows.firstIndex(where: { $0.id == source.id }),
            let to = rows.firstIndex(where: { $0.id == other.id })
        else { return }
        rows.insert(rows.remove(at: from), at: to)
    }

    /// Puts the viewer's own rows below the app's, each keeping its order.
    public mutating func moveOwnRowsLast() {
        rows = rows.filter(\.source.isBuiltIn) + rows.filter { !$0.source.isBuiltIn }
    }
}
