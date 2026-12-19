import Foundation

/// The token of an answer's next page. A shelf or section inside the feed can carry a token too,
/// which only pages that shelf, so the feed's own wins.
struct NextPage {
    private var feedToken: String?
    private var shelfToken: String?
    private var shelfNesting = 0

    var token: String? { feedToken ?? shelfToken }

    /// Keeps the token `node` carries itself. TVHTML5 has it in `continuations`, next to the items;
    /// WEB in a `continuationItemRenderer`, as the last item.
    mutating func note(in node: JSONNode) {
        guard let token = Self.token(in: node) else { return }
        if shelfNesting == 0 { feedToken = token } else { shelfToken = token }
    }

    mutating func enterShelf() { shelfNesting += 1 }
    mutating func leaveShelf() { shelfNesting -= 1 }
    var isInShelf: Bool { shelfNesting > 0 }

    static func token(in node: JSONNode) -> String? {
        let endpoint = node["continuationItemRenderer", "continuationEndpoint"]
        return endpoint["continuationCommand", "token"].string
            // Next to a command that sends the statistics.
            ?? endpoint["commandExecutorCommand", "commands"].list.lazy
            .compactMap { $0["continuationCommand", "token"].string }.first
            ?? node["continuations"].list.first?["nextContinuationData", "continuation"].string
    }
}
