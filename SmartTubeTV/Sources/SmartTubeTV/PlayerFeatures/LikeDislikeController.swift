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

    /// Seeds `likeStatus` from a previously-fetched `nextInfo` without making an API call.
    func setLikeStatus(_ status: LikeStatus) {
        likeStatus = status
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

    /// Toggles the like state for `videoId` (optimistic update; rolls back on failure).
    /// No-op if `videoId` is nil.
    func like(videoId: String?) {
        guard let videoId else { return }
        let prev = likeStatus
        likeStatus = prev == .like ? .none : .like
        Task {
            do {
                if prev == .like {
                    try await api.removeLike(videoId: videoId)
                } else {
                    try await api.like(videoId: videoId)
                }
            } catch {
                self.likeStatus = prev
                logError("like failed: \(String(describing: error))")
            }
        }
    }

    /// Toggles the dislike state for `videoId` (optimistic update; rolls back on failure).
    /// No-op if `videoId` is nil.
    func dislike(videoId: String?) {
        guard let videoId else { return }
        let prev = likeStatus
        likeStatus = prev == .dislike ? .none : .dislike
        Task {
            do {
                if prev == .dislike {
                    try await api.removeLike(videoId: videoId)
                } else {
                    try await api.dislike(videoId: videoId)
                }
            } catch {
                self.likeStatus = prev
                logError("dislike failed: \(String(describing: error))")
            }
        }
    }
}
