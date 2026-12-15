import CryptoKit
import Foundation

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
// Queries the DeArrow API for community titles and thumbnails.

public actor DeArrowService {

    private let session: URLSession
    private let baseURL = "https://sponsor.ajay.app/api/branding"

    public init() {
        let config = URLSessionConfiguration.default
        self.session = URLSession(configuration: config)
    }

    /// Test-only hook for injecting a stubbed `URLSession`.
    init(session: URLSession) {
        self.session = session
    }

    public struct BrandingInfo: Sendable, Codable {
        public let title: String?
        public let thumbnailTimestamp: Double?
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
            title: best("titles")?["title"] as? String,
            thumbnailTimestamp: best("thumbnails")?["timestamp"] as? Double
        )
    }

    /// The DeArrow thumbnail server's frame of `videoId` at `timestamp` seconds. It answers
    /// 204 with no image while the frame is not rendered yet, so callers need a fallback. The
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
