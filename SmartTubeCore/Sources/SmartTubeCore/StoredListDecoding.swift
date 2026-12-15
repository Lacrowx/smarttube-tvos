import Foundation

// MARK: - Stored lists, decoded entry by entry
//
// A store decodes its saved list or dictionary one entry at a time: an entry another release
// wrote differently is skipped, instead of failing the whole decode and leaving the store
// empty, which the next save would then write over the saved data.

protocol DecodableEntryByEntry: Decodable {
    static func decodeSkippingBadEntries(from data: Data) throws -> Self
}

/// An entry that decodes to nil instead of failing the list it is in.
private struct SkippableEntry<Entry: Decodable>: Decodable {
    let entry: Entry?

    init(from decoder: any Decoder) throws {
        entry = try? Entry(from: decoder)
    }
}

extension Array: DecodableEntryByEntry where Element: Decodable {
    static func decodeSkippingBadEntries(from data: Data) throws -> [Element] {
        try JSONDecoder().decode([SkippableEntry<Element>].self, from: data).compactMap(\.entry)
    }
}

extension Dictionary: DecodableEntryByEntry where Key == String, Value: Decodable {
    static func decodeSkippingBadEntries(from data: Data) throws -> [String: Value] {
        try JSONDecoder().decode([String: SkippableEntry<Value>].self, from: data).compactMapValues(\.entry)
    }
}
