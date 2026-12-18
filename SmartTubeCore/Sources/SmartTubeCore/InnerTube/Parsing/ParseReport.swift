import Foundation

/// What the app understands of the items in an answer, by renderer. It looks at the whole answer,
/// so it also counts items a feed's parser walked past.
struct ParseReport: Equatable {
    private(set) var found: [String: Int] = [:]
    /// By renderer and reason.
    private(set) var dropped: [String: Int] = [:]
    /// Elements of a list that look like a video's card (a link and a picture), in a renderer the
    /// app doesn't know.
    private(set) var unknown: [String: Int] = [:]
    private var withoutTitle: [String: Int] = [:]
    private var withoutThumbnail: [String: Int] = [:]

    init(of answer: JSONNode) { read(answer, depth: 0) }

    private var itemCount: Int { [found, dropped, unknown].reduce(0) { $0 + $1.values.reduce(0, +) } }

    private mutating func read(_ node: JSONNode, depth: Int) {
        guard depth < JSONNode.searchDepth else { return }
        for element in node.list {
            let before = itemCount
            read(element, depth: depth + 1)
            if itemCount == before { noteIfUnknown(element) }
        }
        guard let object = node.object, !noteItem(in: node) else { return }
        for (key, value) in object {
            if FeedItems.adRenderers.contains(key) {
                dropped["\(key) (ad)", default: 0] += 1
            } else if !FeedItems.besideTheFeed.contains(key) {
                read(JSONNode(value), depth: depth + 1)
            }
        }
    }

    private mutating func noteItem(in node: JSONNode) -> Bool {
        guard let (key, result) = InnerTubeAPI.videoItem(in: node) else { return false }
        switch result {
        case .success(let video):
            found[key, default: 0] += 1
            if video.title.isEmpty { withoutTitle[key, default: 0] += 1 }
            if video.thumbnailURL == nil { withoutThumbnail[key, default: 0] += 1 }
        case .failure(let item):
            dropped["\(key) (\(item.reason))", default: 0] += 1
        }
        return true
    }

    private mutating func noteIfUnknown(_ element: JSONNode) {
        guard let object = element.object,
            let key = object.keys.sorted().first(where: { $0.hasSuffix("Renderer") || $0.hasSuffix("ViewModel") }),
            FeedItems.videos.count(in: object) > 0, element.holdsImage
        else { return }
        unknown[key, default: 0] += 1
    }

    /// What the parsers need work for: unknown renderers, and a field no item of a renderer has any
    /// more. nil when there is nothing.
    var notUnderstood: String? {
        let parts = [
            ("unknown", Array(unknown.keys)), ("without title", renderers(allIn: withoutTitle)),
            ("without thumbnail", renderers(allIn: withoutThumbnail)),
        ].filter { !$0.1.isEmpty }
        return parts.isEmpty
            ? nil : parts.map { "\($0): \($1.sorted().joined(separator: ", "))" }.joined(separator: "; ")
    }

    private func renderers(allIn missing: [String: Int]) -> [String] {
        missing.filter { found[$0.key] == $0.value }.map(\.key)
    }
}

extension ParseReport: CustomStringConvertible {
    var description: String {
        let parts = [("found", found), ("dropped", dropped), ("unknown", unknown)].filter { !$0.1.isEmpty }
        return parts.isEmpty
            ? "no items"
            : parts.map { name, counts in
                "\(name): " + counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
            }.joined(separator: "; ")
    }
}

extension JSONNode {
    fileprivate var holdsImage: Bool {
        find { $0["thumbnails"].lastImageURL ?? $0["sources"].lastImageURL } != nil
    }
}
