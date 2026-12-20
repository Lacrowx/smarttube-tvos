import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Comments, from a comments (or replies) continuation

extension InnerTubeAPI {

    /// The comments, each with its replies token when it has replies.
    nonisolated func parseComments(from json: [String: Any]) -> [Comment] {
        let replyTokens = Self.parseReplyTokens(from: json)
        var comments = Self.parseCommentEntities(from: json)
        if comments.isEmpty { comments = Self.parseCommentRenderers(from: json) }
        tubeLog.notice(
            "parseComments → \(comments.count, privacy: .public), top-level keys \(Array(json.keys.prefix(6)), privacy: .public)"
        )
        return comments.map { comment in
            var comment = comment
            comment.repliesContinuation = replyTokens[comment.id]
            return comment
        }
    }

    /// The token of the next comments page: the `continuationItemRenderer` at the end of the
    /// list. The sort menu's tokens (in the header) are not followed.
    static func parseCommentsNextPageToken(from json: [String: Any]) -> String? {
        JSONNode(json)["onResponseReceivedEndpoints"].list.lazy.compactMap { endpoint -> String? in
            let reload = endpoint["reloadContinuationItemsCommand"]
            let command = reload.exists ? reload : endpoint["appendContinuationItemsAction"]
            guard command["slot"].string != "RELOAD_CONTINUATION_SLOT_HEADER" else { return nil }
            return command["continuationItems"].list.last?["continuationItemRenderer"].find(\.continuationToken)
        }.last
    }

    /// Each comment thread's replies token, by comment ID. A thread is a
    /// `commentThreadRenderer`: its comment (`commentViewModel`, or the legacy `commentRenderer`)
    /// and, when it has replies, a `continuationItemRenderer` in `replies.commentRepliesRenderer`.
    static func parseReplyTokens(from json: [String: Any]) -> [String: String] {
        var tokens: [String: String] = [:]
        JSONNode(json).forEachObject { object in
            let thread = object["commentThreadRenderer"]
            guard thread.object != nil else { return true }
            let id =
                thread["commentViewModel", "commentViewModel", "commentId"].string
                ?? thread["comment", "commentRenderer", "commentId"].string
            let more = thread["replies", "commentRepliesRenderer", "contents"].list
                .map { $0["continuationItemRenderer"] }.first(where: \.exists)
            if let id, let token = more?.find(\.continuationToken) { tokens[id] = token }
            return false
        }
        return tokens
    }

    /// Comments in the entity format: `frameworkUpdates.entityBatchUpdate.mutations[].payload.commentEntityPayload`.
    /// The list in `onResponseReceivedEndpoints` then only refers to them.
    static func parseCommentEntities(from json: [String: Any]) -> [Comment] {
        JSONNode(json)["frameworkUpdates", "entityBatchUpdate", "mutations"].list.compactMap { mutation in
            let comment = mutation["payload", "commentEntityPayload"]
            guard comment.object != nil else { return nil }
            let (properties, author) = (comment["properties"], comment["author"])
            // The counts are in `toolbar`; older responses had them in `toolbarState`.
            let toolbar = comment["toolbar"].exists ? comment["toolbar"] : properties["toolbarState"]
            return Comment(
                id: properties["commentId"].string ?? UUID().uuidString,
                author: author["displayName"].string ?? "",
                authorAvatarURL: author["avatarThumbnailUrl"].url,
                text: properties["content", "content"].string ?? "",
                likeCount: commentCount(toolbar["likeCountNotliked"].string),
                publishedTime: properties["publishedTime"].string ?? "",
                isLiked: toolbar["likeState"].string == "LIKE_STATE_LIKED",
                replyCount: commentCount(toolbar["replyCount"].string)
            )
        }
    }

    /// Comments in the older format, a `commentRenderer` each.
    private static func parseCommentRenderers(from json: [String: Any]) -> [Comment] {
        var comments: [Comment] = []
        JSONNode(json).forEachObject { object in
            let comment = object["commentRenderer"]
            guard comment.object != nil else { return true }
            comments.append(
                Comment(
                    id: comment["commentId"].string ?? UUID().uuidString,
                    author: comment["authorText"].text ?? "",
                    authorAvatarURL: comment["authorThumbnail", "thumbnails"].lastImageURL,
                    text: comment["contentText"].text ?? "",
                    likeCount: commentCount(comment["voteCount"].text),
                    publishedTime: comment["publishedTimeText"].text ?? "",
                    isLiked: comment["isLiked"].bool ?? false
                ))
            return false
        }
        return comments
    }

    /// A comment's like or reply count as shown, or "" when it has none: YouTube sends a blank
    /// (a single space) or "0" for a comment nobody liked.
    static func commentCount(_ raw: String?) -> String {
        let count = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return count == "0" ? "" : count
    }
}

extension JSONNode {
    fileprivate var continuationToken: String? { self["continuationCommand", "token"].string }
}
