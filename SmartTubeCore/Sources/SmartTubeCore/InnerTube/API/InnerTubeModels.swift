import Foundation

// MARK: - LikeStatus

public enum LikeStatus: Sendable, Codable {
    case like
    case dislike
    case none
}

// MARK: - NextInfo

/// Combined result from the `/next` InnerTube endpoint.
public struct NextInfo: Sendable, Codable {
    public let relatedVideos: [Video]
    public let likeStatus: LikeStatus
    public var chapters: [Chapter]
    /// Whether the account subscribes to the video's channel, when the signed-in response says;
    /// `nil` signed out or when it doesn't (see `InnerTubeAPI.parseSubscribed`).
    public var isSubscribed: Bool?
    /// The video's like count, when the response carries one (`InnerTubeAPI.parseLikeCount`).
    public var likeCount: Int?
    /// When the video was published, when the response says (`InnerTubeAPI.parsePublishedDate`).
    public var publishedAt: Date?
    /// Loads the first page of comments (`InnerTubeAPI.fetchMoreComments(continuation:)`);
    /// nil when comments are off or the response has none.
    public var commentsContinuation: String?
    /// The description in English, as the feeds' titles are (`InnerTubeAPI.parseDescription`).
    public var description: String?
    /// The title in English, as the feeds give it (`InnerTubeAPI.parseTitle`).
    public var title: String?
    /// What YouTube suggests to the account instead of `relatedVideos`: other videos, which it marks
    /// when they are in 4K or 8K. nil signed out.
    public var accountRelatedVideos: [Video]?

    /// `accountRelatedVideos` with the setting More 4K Badges, where there are any; else `relatedVideos`.
    public func relatedVideos(moreResolutionBadges: Bool) -> [Video] {
        guard moreResolutionBadges, let accountRelatedVideos, !accountRelatedVideos.isEmpty else {
            return relatedVideos
        }
        return accountRelatedVideos
    }
}

// MARK: - Comment

/// A single top-level YouTube comment returned by the `/next` continuation endpoint.
public struct Comment: Sendable, Identifiable {
    public let id: String
    public let author: String
    public let authorAvatarURL: URL?
    public let text: String
    public let likeCount: String
    public let publishedTime: String
    public let isLiked: Bool
    /// e.g. "749"; empty when there are none.
    public var replyCount: String = ""
    /// Loads the first page of replies (`InnerTubeAPI.fetchMoreComments(continuation:)`);
    /// nil for a reply, or a comment without replies.
    public var repliesContinuation: String?
}

extension Comment {
    /// "927 likes · 9 replies", singular for one; nil when it has neither. The parser leaves a
    /// count empty when there are none.
    public var countsLine: String? {
        var parts: [String] = []
        if !likeCount.isEmpty {
            parts.append(likeCount == "1" ? String(localized: "1 like") : String(localized: "\(likeCount) likes"))
        }
        if !replyCount.isEmpty {
            parts.append(replyCount == "1" ? String(localized: "1 reply") : String(localized: "\(replyCount) replies"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// One page of top-level comments; `continuation` fetches the next.
public struct CommentsPage: Sendable {
    public let comments: [Comment]
    public let continuation: String?
}

// MARK: - Safe array subscript

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
