import Foundation

/// A row of the Live page: streams that are live now.
public struct LiveShelf: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable {
        /// From the channels the account is subscribed to.
        case subscriptions
        case liveNow, news, gaming, sports

        /// The kind of a shelf of YouTube's Live channel, by its title in the language the app asks
        /// for (English). nil for its recordings and for what is still to come.
        init?(youTubeTitle: String?) {
            switch youTubeTitle {
            case "Live Now": self = .liveNow
            case "Live Now - News": self = .news
            case "Live Now - Gaming": self = .gaming
            case "Live Now - Sports": self = .sports
            default: return nil
            }
        }
    }

    public let kind: Kind
    public var videos: [Video]
    public var id: Kind { kind }

    public init(kind: Kind, videos: [Video]) {
        self.kind = kind
        self.videos = videos
    }
}
