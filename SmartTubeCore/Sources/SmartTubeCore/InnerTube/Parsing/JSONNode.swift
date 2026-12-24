import Foundation

/// A place in a YouTube answer, read without casts. Below a missing key, or a value of another
/// type, everything reads as nil (or as an empty list), so one look reaches any depth:
/// `tile["header", "tileHeaderRenderer", "thumbnail"]`. Codable doesn't fit these answers: the same
/// field moves between places and types.
struct JSONNode {
    let value: Any?
    /// The object at this place.
    let object: [String: Any]?

    init(_ value: Any?) {
        self.value = value
        object = value as? [String: Any]
    }

    subscript(_ key: String) -> JSONNode { JSONNode(object?[key]) }

    subscript(_ path: String...) -> JSONNode { path.reduce(self) { $0[$1] } }

    /// Whether there is a value, of any type.
    var exists: Bool { value != nil }
    var string: String? { value as? String }
    var int: Int? { value as? Int }
    var double: Double? { value as? Double }
    var bool: Bool? { value as? Bool }
    /// For a field YouTube sends as a whole number or a fraction: `int` reads only the first.
    var number: NSNumber? { value as? NSNumber }
    var url: URL? { string.flatMap { URL(string: $0) } }
    /// The elements of an array.
    var list: [JSONNode] { (value as? [Any])?.map { JSONNode($0) } ?? [] }

    // MARK: - Search

    /// How far down a search looks. The deepest recorded answer has 47 levels.
    static let searchDepth = 60

    /// Shows `visit` every object from here down, outermost first; it returns whether to look inside.
    func forEachObject(_ visit: (JSONNode) -> Bool) {
        search(depth: 0, visit)
    }

    private func search(depth: Int, _ visit: (JSONNode) -> Bool) {
        guard depth < Self.searchDepth else { return }
        if let object {
            guard visit(self) else { return }
            for value in object.values { JSONNode(value).search(depth: depth + 1, visit) }
        } else {
            for node in list { node.search(depth: depth + 1, visit) }
        }
    }

    /// The first answer `read` gives, asked of every object from here down, outermost first.
    func find<T>(_ read: (JSONNode) -> T?) -> T? {
        find(depth: 0, read)
    }

    private func find<T>(depth: Int, _ read: (JSONNode) -> T?) -> T? {
        guard depth < Self.searchDepth else { return nil }
        if let object {
            if let found = read(self) { return found }
            for value in object.values {
                if let found = JSONNode(value).find(depth: depth + 1, read) { return found }
            }
        } else {
            for node in list {
                if let found = node.find(depth: depth + 1, read) { return found }
            }
        }
        return nil
    }
}

// MARK: - The shapes YouTube repeats

extension JSONNode {
    /// A text object: its `simpleText`, or its `runs` joined.
    var text: String? {
        if let simple = self["simpleText"].string { return simple }
        guard self["runs"].value is [Any] else { return nil }
        return self["runs"].list.compactMap { $0["text"].string }.joined()
    }

    /// An author line can name several channels ("Inequality Media and Robert Reich"): the name of
    /// `channelId`, or the whole line when it has no run of its own (#118).
    func text(ofChannel channelId: String) -> String? {
        let run = self["runs"].list.first {
            $0["navigationEndpoint"].browseId == channelId
                && $0["text"].string?.contains(where: { !$0.isWhitespace }) == true
        }
        return run?["text"].string ?? text
    }

    /// A view model's text, its `content`; older answers have a text object there.
    var content: String? { self["content"].string ?? text }

    /// A view model's image: its list of sizes, which older answers have as `thumbnails`.
    var viewModelImages: JSONNode { self["sources"].exists ? self["sources"] : self["thumbnails"] }

    /// A list of image sizes: the last one, the largest.
    var lastImageURL: URL? { list.last?["url"].httpsURL }

    /// A list of image sizes: whether one is taller than wide.
    var hasPortraitImage: Bool {
        list.contains { size in
            let (width, height) = (size["width"].int ?? 0, size["height"].int ?? 0)
            return height > width && width > 0
        }
    }

    /// A command, or a run's endpoint: the page it opens.
    var browseId: String? { self["browseEndpoint", "browseId"].string }

    /// A command: the `UC…` ID of the channel it opens.
    var channelId: String? { browseId.flatMap { $0.hasPrefix("UC") ? $0 : nil } }

    /// A base64 protobuf, such as a command's `params`: its bytes as text, to look for a string in it.
    var decodedProtobuf: String? {
        string?.removingPercentEncoding.flatMap(Data.init(base64URL:))
            .flatMap { String(data: $0, encoding: .isoLatin1) }
    }

    /// An author line: the page its first run opens.
    var bylineChannelId: String? { self["runs"].list.first?["navigationEndpoint"].browseId }
}

extension Data {
    /// Base64 as YouTube writes it into addresses and answers: URL-safe, often without padding.
    init?(base64URL text: String) {
        let unpadded = text.prefix { $0 != "=" }
        let base64 = unpadded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: base64 + String(repeating: "=", count: (4 - unpadded.count % 4) % 4))
    }
}
