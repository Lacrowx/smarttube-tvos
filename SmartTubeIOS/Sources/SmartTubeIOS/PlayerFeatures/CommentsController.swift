import Foundation
import SmartTubeIOSCore

// MARK: - Comments
//
// Shared between PlaybackViewModel (standard player) and TOSPlayerViewModel
// (TOS player). `videoId` is supplied per call so each adapter can keep its own
// video-id resolution (`(vm.playerInfo?.video ?? video).id` vs. `self.videoId`).

/// Fetches and caches the top-level comments of one video, page by page.
@MainActor
@Observable
final class CommentsController {

    private(set) var comments: [Comment] = []
    private(set) var isLoading = false
    /// The last request failed (shown as an error with Try Again, not as "No comments").
    private(set) var failed = false
    /// The video `comments` belong to; another video starts over.
    private(set) var videoId: String?
    private var continuation: String?
    /// A video's comments: a new video's load cancels the old one.
    private var task: Task<Void, Never>?
    /// The replies opened so far, kept with the video's comments. Not observed: created while
    /// a view is built.
    @ObservationIgnored private var repliesByComment: [Comment.ID: CommentRepliesController] = [:]

    var hasMore: Bool { continuation != nil }

    private let api: InnerTubeAPI
    private let logError: (String) -> Void

    init(api: InnerTubeAPI, logError: @escaping (String) -> Void = { _ in }) {
        self.api = api
        self.logError = logError
    }

    /// Fetches the first page for `videoId`. No-op if that video's comments are loaded or
    /// loading; another video replaces them.
    func load(videoId: String) {
        if self.videoId == videoId, !comments.isEmpty || isLoading { return }
        task?.cancel()
        self.videoId = videoId
        comments = []
        continuation = nil
        repliesByComment = [:]
        fetch(videoId: videoId) { [api] in try await api.fetchComments(videoId: videoId) }
    }

    /// The replies of one of this video's comments; nil when it has none.
    func replies(of comment: Comment) -> CommentRepliesController? {
        if let replies = repliesByComment[comment.id] { return replies }
        guard let replies = CommentRepliesController(comment: comment, api: api, logError: logError) else {
            return nil
        }
        repliesByComment[comment.id] = replies
        return replies
    }

    /// Fetches the next page, if there is one.
    func loadMore() {
        guard let videoId, let token = continuation, !isLoading else { return }
        fetch(videoId: videoId) { [api] in try await api.fetchMoreComments(continuation: token) }
    }

    /// Tries the failed request again.
    func retry() {
        guard let videoId else { return }
        if comments.isEmpty {
            self.videoId = nil
            load(videoId: videoId)
        } else {
            loadMore()
        }
    }

    private func fetch(videoId: String, _ request: @escaping @Sendable () async throws -> CommentsPage) {
        isLoading = true
        failed = false
        task = Task {
            do {
                let page = try await request()
                guard !Task.isCancelled, self.videoId == videoId else { return }
                let known = Set(comments.map(\.id))
                comments += page.comments.filter { !known.contains($0.id) }
                continuation = page.continuation
            } catch {
                guard !Task.isCancelled, self.videoId == videoId else { return }
                failed = true
                logError("fetchComments failed: \(String(describing: error))")
            }
            isLoading = false
        }
    }
}

// MARK: - Replies

/// The replies of one comment, page by page. From `CommentsController.replies(of:)`.
@MainActor
@Observable
final class CommentRepliesController {
    /// The comment replied to.
    let comment: Comment
    private(set) var replies: [Comment] = []
    private(set) var isLoading = false
    /// The last request failed (shown as an error with Try Again).
    private(set) var failed = false
    /// The next page; first the comment's `repliesContinuation`.
    private var continuation: String?

    var hasMore: Bool { continuation != nil }

    private let api: InnerTubeAPI
    private let logError: (String) -> Void

    /// Nil when `comment` has no replies.
    init?(comment: Comment, api: InnerTubeAPI, logError: @escaping (String) -> Void) {
        guard let token = comment.repliesContinuation else { return nil }
        self.comment = comment
        continuation = token
        self.api = api
        self.logError = logError
    }

    /// Fetches the first page, unless it is loaded or loading.
    func load() {
        guard replies.isEmpty else { return }
        loadMore()
    }

    /// Fetches the next page, if there is one. Also tries a failed request again.
    func loadMore() {
        guard let token = continuation, !isLoading else { return }
        isLoading = true
        failed = false
        Task {
            do {
                let page = try await api.fetchMoreComments(continuation: token)
                let known = Set(replies.map(\.id))
                replies += page.comments.filter { !known.contains($0.id) }
                continuation = page.continuation
            } catch {
                failed = true
                logError("fetchCommentReplies failed: \(String(describing: error))")
            }
            isLoading = false
        }
    }
}
