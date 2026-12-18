import Foundation

/// What a parser made of the items in an answer, by renderer.
struct ParseReport: Equatable, CustomStringConvertible {
    private(set) var found: [String: Int] = [:]
    private(set) var dropped: [String: Int] = [:]
    private(set) var unknown: [String: Int] = [:]

    mutating func add(_ key: String, _ result: Result<Video, DroppedItem>) {
        switch result {
        case .success: found[key, default: 0] += 1
        case .failure(let item): addDropped(key, reason: item.reason)
        }
    }

    mutating func addDropped(_ key: String, reason: String) { dropped["\(key) (\(reason))", default: 0] += 1 }

    mutating func addUnknown(_ key: String) { unknown[key, default: 0] += 1 }

    var description: String {
        let parts = [("found", found), ("dropped", dropped), ("unknown", unknown)].compactMap { name, counts in
            counts.isEmpty ? nil : "\(name) \(Self.list(counts))"
        }
        return parts.isEmpty ? "no items" : parts.joined(separator: "; ")
    }

    private static func list(_ counts: [String: Int]) -> String {
        counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
    }
}
