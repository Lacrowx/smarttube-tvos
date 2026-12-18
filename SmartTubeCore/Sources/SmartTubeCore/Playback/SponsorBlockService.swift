import CryptoKit
import Foundation
import os

// MARK: - SponsorBlockService
//
// Queries the SponsorBlock API (https://sponsor.ajay.app) for segments of a video.

public actor SponsorBlockService {

    private let session: URLSession
    private let baseURL = "https://sponsor.ajay.app/api"

    public init() {
        let config = URLSessionConfiguration.default
        self.session = URLSession(configuration: config)
    }

    /// Test-only hook for injecting a stubbed `URLSession` (mirrors `InnerTubeAPI`'s
    /// equivalent init) — lets unit tests assert on the exact request `reportIncorrect`
    /// builds without hitting the live SponsorBlock API.
    init(session: URLSession) {
        self.session = session
    }

    /// Fetches sponsor segments for `videoId`. Returns an empty array when SponsorBlock has
    /// no segments for the video (a 200 without it, or a 404), and `nil` when the lookup
    /// failed (network error, 429, 5xx, undecodable answer) so callers don't cache the miss.
    ///
    /// Uses SponsorBlock's privacy lookup: the request carries only the first 4 hex
    /// characters of the video ID's SHA-256, so the server never learns which video is
    /// playing. It answers with every video sharing that prefix; ours is picked locally.
    public func fetchSegments(videoId: String, categories: Set<SponsorSegment.Category>) async -> [SponsorSegment]? {
        guard !categories.isEmpty else { return [] }
        let cats = categories.map { "\"\($0.rawValue)\"" }.joined(separator: ",")
        let urlStr = "\(baseURL)/skipSegments/\(Self.hashPrefix(of: videoId))?categories=[\(cats)]"
        guard let url = URL(string: urlStr.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? urlStr)
        else { return nil }

        switch await sponsorAPIData(session: session, url: url) {
        case .noData:
            return []
        case .failed:
            return nil
        case .data(let data):
            guard let videos = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
            let raw = videos.first { $0["videoID"] as? String == videoId }?["segments"] as? [[String: Any]] ?? []
            return raw.compactMap { parse($0) }
        }
    }

    /// First 4 hex characters of the SHA-256 of `videoId`, as SponsorBlock's hash lookup expects.
    static func hashPrefix(of videoId: String) -> String {
        SHA256.hash(data: Data(videoId.utf8)).prefix(2).map { String(format: "%02x", $0) }.joined()
    }

    private func parse(_ dict: [String: Any]) -> SponsorSegment? {
        guard
            let segment = dict["segment"] as? [Double],
            segment.count == 2,
            let categoryStr = dict["category"] as? String,
            let category = SponsorSegment.Category(rawValue: categoryStr)
        else { return nil }
        return SponsorSegment(
            start: segment[0], end: segment[1], category: category, apiUUID: dict["UUID"] as? String)
    }

}

// MARK: - SponsorBlockUserID
//
// SponsorBlock's vote/submit endpoints require a `userID` even for fully anonymous
// use — it's a random, locally-generated, non-account-linked string used only to
// rate-limit abuse. Generated once and persisted so repeat votes from this install
// are attributed consistently (matters for SponsorBlock's own reputation system,
// even though the app never surfaces an identity for it).

// MARK: - DeArrowService
//
// Queries the DeArrow API for community titles and thumbnails, and remembers the answers.

public actor DeArrowService {

    /// The app's: the cards, the player and its prefetch share what it looked up.
    public static let shared = DeArrowService(
        session: URLSession(configuration: .default), file: URL.cachesDirectory.appending(path: "dearrow.json"))

    /// A saved answer shows at once, also at the next launch, and is looked up again when it is
    /// older than this: new videos get their titles within hours.
    static let freshFor: TimeInterval = 4 * 3600
    static let keepFor: TimeInterval = 7 * 24 * 3600

    private struct Entry: Codable {
        let info: BrandingInfo
        let loaded: Date
    }

    private let session: URLSession
    private let baseURL = "https://sponsor.ajay.app/api/branding"
    private let file: URL?
    private let entries: OSAllocatedUnfairLock<[String: Entry]>
    private var lookups: [String: Task<BrandingInfo?, Never>] = [:]
    private var isSaveScheduled = false

    init(session: URLSession, file: URL? = nil, now: Date = Date()) {
        self.session = session
        self.file = file
        let saved =
            file.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        entries = OSAllocatedUnfairLock(
            initialState: saved.filter { now.timeIntervalSince($0.value.loaded) < Self.keepFor })
    }

    public struct BrandingInfo: Sendable, Codable {
        public let title: String?
        public let thumbnailTimestamp: Double?
    }

    /// The branding of `videoId` when it has been looked up before.
    nonisolated public func cached(_ videoId: String) -> BrandingInfo? {
        entries.withLock { $0[videoId]?.info }
    }

    /// The branding of `videoId`, looked up once however many views ask for it. When the lookup
    /// fails, the last answer, or nil without one.
    public func branding(for videoId: String, now: Date = Date()) async -> BrandingInfo? {
        let known = entries.withLock { $0[videoId] }
        if let known, now.timeIntervalSince(known.loaded) < Self.freshFor { return known.info }
        if let running = lookups[videoId] { return await running.value ?? known?.info }
        let lookup = Task { await fetchBranding(videoId: videoId) }
        lookups[videoId] = lookup
        let info = await lookup.value
        lookups[videoId] = nil
        guard let info else { return known?.info }
        entries.withLock { $0[videoId] = Entry(info: info, loaded: now) }
        scheduleSave()
        return info
    }

    /// One write for a screenful of cards.
    private func scheduleSave() {
        guard file != nil, !isSaveScheduled else { return }
        isSaveScheduled = true
        Task {
            try? await Task.sleep(for: .seconds(3))
            save()
        }
    }

    func save() {
        isSaveScheduled = false
        guard let file, let data = try? JSONEncoder().encode(entries.withLock { $0 }) else { return }
        try? data.write(to: file, options: .atomic)
    }

    /// Community branding for `videoId`. Like SponsorBlock's lookup, it sends only the first
    /// characters of the video ID's SHA-256, and picks our video out of the videos sharing them.
    /// An empty `BrandingInfo` when DeArrow has nothing for the video (including a 404), and
    /// `nil` when the lookup failed (network error, 429, 5xx, undecodable answer) so callers
    /// don't cache the miss.
    public func fetchBranding(videoId: String) async -> BrandingInfo? {
        guard let url = URL(string: "\(baseURL)/\(SponsorBlockService.hashPrefix(of: videoId))") else { return nil }
        switch await sponsorAPIData(session: session, url: url) {
        case .noData: return BrandingInfo(title: nil, thumbnailTimestamp: nil)
        case .failed: return nil
        case .data(let data): return Self.parseBranding(data, videoId: videoId)
        }
    }

    /// Picks `videoId`'s community title and thumbnail from a `/api/branding/<hash prefix>`
    /// response, which maps each video ID to its submissions. The API sorts submissions best
    /// first; the first one that is locked or not downvoted wins. A winner marked `original`
    /// means the community keeps YouTube's own title or thumbnail, so there is nothing to
    /// replace. `nil` when the answer is not a JSON object.
    static func parseBranding(_ data: Data, videoId: String) -> BrandingInfo? {
        guard let videos = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let json = videos[videoId] as? [String: Any] ?? [:]
        func best(_ key: String) -> [String: Any]? {
            let winner = (json[key] as? [[String: Any]])?.first {
                ($0["locked"] as? Bool ?? false) || ($0["votes"] as? Int ?? 0) >= 0
            }
            return (winner?["original"] as? Bool ?? false) ? nil : winner
        }
        return BrandingInfo(
            title: (best("titles")?["title"] as? String).map(displayTitle),
            thumbnailTimestamp: best("thumbnails")?["timestamp"] as? Double
        )
    }

    /// A ">" before a word tells DeArrow's own apps to leave that word's capitals alone.
    private static func displayTitle(_ title: String) -> String {
        title.replacing(/(^|\s)>(\S)/) { "\($0.1)\($0.2)" }
    }

    /// The DeArrow thumbnail server's frame of `videoId` at `timestamp` seconds. It answers
    /// 204 with no image while the frame is not rendered yet (often, for a rarely seen video),
    /// so callers need a fallback. The
    /// server takes only the video ID itself, so it learns which videos are shown (Settings ›
    /// DeArrow Thumbnails).
    public static func thumbnailURL(videoId: String, timestamp: Double) -> URL? {
        var comps = URLComponents(string: "https://dearrow-thumb.ajay.app/api/v1/getThumbnail")
        comps?.queryItems = [
            URLQueryItem(name: "videoID", value: videoId),
            URLQueryItem(name: "time", value: String(timestamp)),
        ]
        return comps?.url
    }
}

// MARK: - SponsorBlock API response

/// What a SponsorBlock-server lookup (segments or DeArrow branding) came back with.
enum SponsorAPIResponse: Sendable {
    /// A 2xx answer to decode.
    case data(Data)
    /// 404: the server has nothing for this video. Safe to cache as "nothing".
    case noData
    /// Network error, 429, 5xx or any other status. Not to be cached.
    case failed
}

/// GETs `url` and sorts the answer into data, "nothing for this video" and failure.
func sponsorAPIData(session: URLSession, url: URL) async -> SponsorAPIResponse {
    guard let (data, response) = try? await session.data(from: url),
        let status = (response as? HTTPURLResponse)?.statusCode
    else { return .failed }
    switch status {
    case 200..<300: return .data(data)
    case 404: return .noData
    default: return .failed
    }
}
