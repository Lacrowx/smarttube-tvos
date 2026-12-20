import Foundation

// MARK: - VideoVoteCounts
//
// The like count the player shows beside Like, from YouTube's `/next` response
// (`NextInfo.likeCount`). YouTube publishes no dislike count.

public struct VideoVoteCounts: Sendable, Equatable {
    public var likes: Int?

    public init(likes: Int? = nil) {
        self.likes = likes
    }

    /// The counts after the user's vote changed from `baseline` (when the counts were fetched)
    /// to `current`: the user's own like is added or taken away at once.
    public func adjusted(from baseline: LikeStatus, to current: LikeStatus) -> VideoVoteCounts {
        func vote(_ status: LikeStatus) -> Int { status == .like ? 1 : 0 }
        return VideoVoteCounts(likes: likes.map { max(0, $0 + vote(current) - vote(baseline)) })
    }
}

// MARK: - CompactCount

/// A count as YouTube shows it: 340, 1.2K, 12K, 1.2M, 3.4B. Truncated, not rounded, so 999,999
/// is 999K rather than 1000K.
public enum CompactCount {
    public static func format(_ count: Int) -> String {
        let value = max(0, count)
        let units: [(Int, String)] = [(1_000_000_000, "B"), (1_000_000, "M"), (1_000, "K")]
        guard let (size, suffix) = units.first(where: { value >= $0.0 }) else { return "\(value)" }
        let whole = value / size
        guard whole < 10 else { return "\(whole)\(suffix)" }
        let tenth = value / (size / 10) % 10
        return tenth == 0 ? "\(whole)\(suffix)" : "\(whole).\(tenth)\(suffix)"
    }
}
