import Foundation
import SmartTubeCore

// MARK: - Like / Dislike
//
// Optimistic like/dislike updates with rollback for PlaybackViewModel. The video id
// and error logging are supplied per call, so the controller needs no back-reference
// to its owning view model.

/// Toggles the like/dislike state for a video via InnerTubeAPI, with an
/// optimistic update that rolls back on failure.
@MainActor
@Observable
final class LikeDislikeController {

    private(set) var likeStatus: LikeStatus = .none

    private let api: any InnerTubeAPIProtocol
    private let logError: (String) -> Void

    init(api: any InnerTubeAPIProtocol, logError: @escaping (String) -> Void) {
        self.api = api
        self.logError = logError
    }

    /// Counts every change of `likeStatus`, so a failed request rolls back only when nothing
    /// (another vote, the next video) has changed it since.
    private var changes = 0

    /// Seeds `likeStatus` from a previously-fetched `nextInfo` without making an API call.
    func setLikeStatus(_ status: LikeStatus) {
        likeStatus = status
        changes += 1
    }

    // MARK: Counts

    /// The counts as fetched, and the user's vote when they were.
    private var fetchedCounts: VideoVoteCounts?
    private var countsBaseline: LikeStatus = .none

    /// The like count to show, with the user's own vote since they were fetched
    /// added or taken away; `nil` when nothing is known.
    var voteCounts: VideoVoteCounts? {
        fetchedCounts?.adjusted(from: countsBaseline, to: likeStatus)
    }

    /// A new video: its YouTube like count (if any), with the vote `likeStatus` holds now.
    func beginCounts(youTubeLikes: Int?) {
        countsBaseline = likeStatus
        fetchedCounts = youTubeLikes.map { VideoVoteCounts(likes: $0) }
    }

    /// Optimistic update; rolls back on failure.
    @discardableResult
    func like(videoId: String?) -> Task<Void, Never>? {
        guard let videoId else { return nil }
        let prev = likeStatus
        setLikeStatus(prev == .like ? .none : .like)
        let change = changes
        return Task {
            do {
                if prev == .like {
                    try await api.removeLike(videoId: videoId)
                } else {
                    try await api.like(videoId: videoId)
                }
            } catch {
                if self.changes == change { self.setLikeStatus(prev) }
                logError("like failed: \(String(describing: error))")
            }
        }
    }

    /// Optimistic update; rolls back on failure.
    @discardableResult
    func dislike(videoId: String?) -> Task<Void, Never>? {
        guard let videoId else { return nil }
        let prev = likeStatus
        setLikeStatus(prev == .dislike ? .none : .dislike)
        let change = changes
        return Task {
            do {
                if prev == .dislike {
                    try await api.removeLike(videoId: videoId)
                } else {
                    try await api.dislike(videoId: videoId)
                }
            } catch {
                if self.changes == change { self.setLikeStatus(prev) }
                logError("dislike failed: \(String(describing: error))")
            }
        }
    }
}
