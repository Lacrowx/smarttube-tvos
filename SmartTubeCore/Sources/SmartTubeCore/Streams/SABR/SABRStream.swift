import Foundation

/// A video's files as YouTube serves them to its own apps: without an address for each file, only one
/// that is asked for media by POST. YouTube's apps report what they have buffered there and get what they
/// lack; reporting everything but one segment gets exactly that segment, so a file can be read
/// in the pieces its index lists, in any order.
public struct SABRStream: Sendable {
    /// What names a file in requests and answers.
    public struct FormatID: Hashable, Sendable {
        let itag: Int
        /// Nil for a live stream's file, which is still being made.
        let lastModified: Int?
        /// Tells the audio tracks of a multi-language video apart.
        let tags: String?
    }

    public struct Format: Sendable {
        public let id: FormatID
        /// Some clients' files have a `url` as well.
        public let description: VideoFormat
        /// How many bytes the file has.
        public var length: Int64?

        var isAudio: Bool { description.mimeType.hasPrefix("audio/") }
        var isHDR: Bool {
            let codecs = DASHToHLS.codecs(fromMimeType: description.mimeType) ?? ""
            return codecs == "vp9.2" || DASHToHLS.videoRange(fromCodecs: codecs) != "SDR"
        }
    }

    /// One segment of a file, as its index lists it.
    public struct Segment: Hashable, Sendable {
        /// Counted from 1.
        let number: Int
        let startMs: Int
        let durationMs: Int

        public init(number: Int, startMs: Int, durationMs: Int) {
            self.number = number
            self.startMs = startMs
            self.durationMs = durationMs
        }
    }

    public enum Piece: Hashable, Sendable {
        /// The file up to its first segment, with the index.
        case header
        case segment(Segment)
        /// The segment of a live stream that is on at `ms`. Its number isn't known before it is there.
        case moment(ms: Int)
        /// How far a live stream has got (`SABRAnswer.liveHead`), without any media.
        case liveHead
    }

    /// How far a live stream has got.
    public struct LiveHead: Equatable, Sendable {
        /// When its newest segment starts.
        let startMs: Int
        /// From here on it can be watched.
        let earliestMs: Int
        /// The newest segment can be watched to its end. While the stream runs, YouTube holds the last ones back.
        let isWhole: Bool
    }

    /// What a request goes by.
    public struct Grant: Sendable {
        public let url: URL
        /// Opaque; passed on from the player answer.
        let configuration: Data
        /// Counts the player answers the stream has had.
        let answer: Int
    }

    public let formats: [Format]
    let client: SABRClient
    /// How long a segment is, for a live stream.
    public var liveSegmentMs: Int?
    let access: SABRAccess

    init(url: URL, formats: [Format], client: SABRClient, configuration: Data) {
        access = SABRAccess(url: url, configuration: configuration)
        self.formats = formats
        self.client = client
    }
}

extension SABRStream {
    public var grant: Grant { access.grant }
    public var url: URL { grant.url }
    var configuration: Data { grant.configuration }

    /// `url` is the address the player answer should have had.
    public func correctAddress(to url: URL) { access.correct(to: url) }

    /// Every request from now on goes to `url`.
    public func move(to url: URL) { access.move(to: url) }

    /// Every request from now on goes to `redirect`, where YouTube sent one. False when that server has failed before.
    public func follow(_ redirect: URL) -> Bool { access.follow(redirect) }

    /// Whether the requests go to a server the player answer doesn't name.
    public var isRedirected: Bool { access.isRedirected }

    /// Whether `leave` has a server to go to.
    public var hasOtherServer: Bool { access.hasOtherServer }

    /// Every request from now on goes to another server than `host`, which failed. False when none is left.
    public func leave(_ host: String) -> Bool { access.leave(host) }

    /// `ask` gets the stream's next player answer, for when this one expires.
    public func renews(with ask: @escaping @Sendable () async throws -> SABRStream?) { access.renews(with: ask) }

    /// YouTube serves the stream no longer than some hours after its player answer.
    public var hasExpired: Bool { access.hasExpired(now: Date()) }

    /// Gets the next player answer when this one is about to expire, and waits for it only when it has.
    public func renewIfExpiring() async { await access.renewIfExpiring(self, now: Date()) }

    /// Gets the next player answer after YouTube refused a request that went by `grant` for want of one. False when
    /// there is none: a stream refused again and again doesn't ask each time.
    public func renew(after grant: Grant) async -> Bool { await access.renew(self, after: grant) }
}

/// The app a stream was issued to. Its requests have to name the same one.
struct SABRClient: Sendable {
    let nameID: Int
    let profile: ClientProfile

    static let iOSGoogleApp = SABRClient(nameID: InnerTubeClients.IOSGoogleApp.nameID, profile: .iOSGoogleApp)
    static let iOSProducer = SABRClient(nameID: InnerTubeClients.IOSProducer.nameID, profile: .iOSProducer)
    static let androidGoogleApp = SABRClient(
        nameID: InnerTubeClients.AndroidGoogleApp.nameID, profile: .androidGoogleApp)
    static let visionOS = SABRClient(nameID: InnerTubeClients.VisionOS.nameID, profile: .visionOS)

    /// Nil for a client whose streams stop after a minute, or that has none.
    init?(_ client: PlayerClient) {
        switch client {
        case .iOSGoogleApp: self = .iOSGoogleApp
        case .iOSProducer: self = .iOSProducer
        case .androidGoogleApp: self = .androidGoogleApp
        case .visionOS: self = .visionOS
        case .tvSamsungSABR: self.init(nameID: InnerTubeClients.TVSamsung.nameID, profile: client.profile)
        default: return nil
        }
    }

    private init(nameID: String, profile: ClientProfile) {
        self.nameID = Int(nameID) ?? 0
        self.profile = profile
    }

    var userAgent: String? { profile.headers["User-Agent"] }

    func text(_ key: String) -> String? {
        if case .string(let value) = profile.client[key] { value } else { nil }
    }
}
