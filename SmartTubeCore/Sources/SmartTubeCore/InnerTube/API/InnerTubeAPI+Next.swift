import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Next (related videos / SuggestionsController equivalent) and comments

extension InnerTubeAPI {

    /// What the anonymous WEB `/next` response gives: related videos and chapters (the TV
    /// response has neither), the like count, the publish date and the comments token.
    struct WebNextParts: Sendable {
        let relatedVideos: [Video]
        let chapters: [Chapter]
        let likeCount: Int?
        let publishedAt: Date?
        let commentsContinuation: String?
        let description: String?
        let title: String?
    }

    /// What only the signed-in TV `/next` response knows: the account's like and subscription,
    /// and its like count for when the WEB response has none.
    struct SignedInNextParts: Sendable {
        let likeStatus: LikeStatus
        let isSubscribed: Bool?
        let likeCount: Int?
        let relatedVideos: [Video]?
    }

    /// How long a `/next` response's comments token is used instead of a new `/next`.
    static let commentsTokenLifetime: TimeInterval = 30 * 60

    /// Fetches related/suggested videos and the current like status for a video.
    /// When authenticated, the TVHTML5 `/next` on youtubei.googleapis.com (Bearer) gives the
    /// account's like status and subscription, and the anonymous WEB `/next` — sent at the same
    /// time — the chapters and comments token the TV response omits, and other related videos.
    /// Without auth, only the WEB client is asked (like status will be .none).
    public func fetchNextInfo(videoId: String) async throws -> NextInfo {
        if authToken != nil {
            async let signedIn = fetchSignedInNextParts(videoId: videoId)
            async let web = fetchWebNextParts(videoId: videoId)
            // The WEB half carries what the player needs (related videos, chapters, comments);
            // without the TV half only the account's like and subscription are unknown.
            let account: SignedInNextParts
            do {
                account = try await signedIn
            } catch {
                tubeLog.error("fetchNextInfo: TV /next failed (\(error.localizedDescription, privacy: .public))")
                account = SignedInNextParts(
                    likeStatus: .none, isSubscribed: nil, likeCount: nil, relatedVideos: nil)
            }
            let parts = try await web
            let subscribedText = account.isSubscribed.map { $0 ? "yes" : "no" } ?? "unknown"
            tubeLog.notice(
                "fetchNextInfo (auth) → related=\(parts.relatedVideos.count, privacy: .public) chapters=\(parts.chapters.count, privacy: .public) subscribed=\(subscribedText, privacy: .public)"
            )
            return NextInfo(
                relatedVideos: parts.relatedVideos, likeStatus: account.likeStatus, chapters: parts.chapters,
                isSubscribed: account.isSubscribed, likeCount: parts.likeCount ?? account.likeCount,
                publishedAt: parts.publishedAt, commentsContinuation: parts.commentsContinuation,
                description: parts.description, title: parts.title,
                accountRelatedVideos: account.relatedVideos)
        }
        let parts = try await fetchWebNextParts(videoId: videoId)
        tubeLog.notice(
            "fetchNextInfo (anon) → related=\(parts.relatedVideos.count, privacy: .public) chapters=\(parts.chapters.count, privacy: .public)"
        )
        return NextInfo(
            relatedVideos: parts.relatedVideos, likeStatus: .none, chapters: parts.chapters,
            likeCount: parts.likeCount, publishedAt: parts.publishedAt,
            commentsContinuation: parts.commentsContinuation, description: parts.description, title: parts.title)
    }

    /// The WEB `/next` for `videoId`, parsed off the actor. Keeps its comments token for
    /// `fetchComments`.
    private func fetchWebNextParts(videoId: String) async throws -> WebNextParts {
        var body = makeBody(client: .web)
        body["videoId"] = videoId
        let answer = try await sendRecorded(profile: .web, endpoint: "next", body: body)
        let entry = answer.entry
        let parts = try await parsed(answer.json) { json in
            self.reportItems(in: json, entry: entry)
            return WebNextParts(
                relatedVideos: self.parseRelatedVideos(from: json), chapters: self.parseChapters(from: json),
                likeCount: Self.parseLikeCount(from: json), publishedAt: self.parsePublishedDate(from: json),
                commentsContinuation: self.parseCommentsContinuationToken(from: json),
                description: self.parseDescription(from: json), title: self.parseTitle(from: json))
        }
        if let token = parts.commentsContinuation {
            commentsTokens = commentsTokens.filter {
                Date().timeIntervalSince($0.value.fetchedAt) < Self.commentsTokenLifetime
            }
            commentsTokens[videoId] = (token, Date())
        }
        return parts
    }

    /// The signed-in TV `/next` for `videoId`, parsed off the actor.
    private func fetchSignedInNextParts(videoId: String) async throws -> SignedInNextParts {
        var body = makeBody(client: .tv)
        body["videoId"] = videoId
        let data = try await send(profile: .tv, endpoint: "next", body: body)
        return try await parsed(data) { json in
            SignedInNextParts(
                likeStatus: self.parseLikeStatus(from: json), isSubscribed: Self.parseSubscribed(from: json),
                likeCount: Self.parseLikeCount(from: json), relatedVideos: self.parseAccountRelatedVideos(from: json))
        }
    }

    // MARK: - Comments

    /// Fetches the first page of top-level comments for a video.
    /// Uses the comments token of this video's latest `/next` (`fetchNextInfo`) when there is
    /// one; otherwise calls the WEB `/next` to extract it from `engagementPanels`.
    /// Returns an empty page when comments are disabled or the token is absent.
    public func fetchComments(videoId: String) async throws -> CommentsPage {
        if let saved = commentsTokens[videoId],
            Date().timeIntervalSince(saved.fetchedAt) < Self.commentsTokenLifetime
        {
            do {
                let page = try await fetchMoreComments(continuation: saved.token)
                tubeLog.notice(
                    "fetchComments videoId=\(videoId, privacy: .public) → \(page.comments.count, privacy: .public) comments (token from /next)"
                )
                return page
            } catch {
                commentsTokens[videoId] = nil
                tubeLog.notice("fetchComments: saved token failed (\(error, privacy: .public)) — fetching /next")
            }
        }
        var body = makeBody(client: .web)
        body["videoId"] = videoId
        let nextData = try await send(profile: .web, endpoint: "next", body: body)
        guard let token = try await parsed(nextData, { self.parseCommentsContinuationToken(from: $0) }) else {
            tubeLog.notice("fetchComments: no comments token for videoId=\(videoId, privacy: .public)")
            return CommentsPage(comments: [], continuation: nil)
        }
        let page = try await fetchMoreComments(continuation: token)
        tubeLog.notice(
            "fetchComments videoId=\(videoId, privacy: .public) → \(page.comments.count, privacy: .public) comments")
        return page
    }
}
