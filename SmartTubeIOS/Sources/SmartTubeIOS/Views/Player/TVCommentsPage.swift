#if os(tvOS)
import SmartTubeIOSCore
import SwiftUI

// MARK: - TVCommentsPage
//
// A video's comments in a panel docked on the right, full height, beside the playing video.
// Opened from the player's Comments tab, whose panel AVKit closes after a few seconds without
// input. Selecting a comment with replies opens them; Back returns to the comments, then to
// the video. So does `idleTimeout` without input.

struct TVCommentsPage: View {
    /// Closes the page after this long without a press or a focus move.
    static let idleTimeout: Duration = .seconds(20)
    /// The panel's content width; its blur reaches on to the screen's right edge.
    static let panelWidth: CGFloat = 760

    let comments: CommentsController
    let close: @MainActor () -> Void
    private let startID: Comment.ID
    /// The comments whose replies are open (one at most).
    @State private var path: [Comment.ID]
    /// Bumped by every press and focus move; restarts the idle timer.
    @State private var activity = 0

    /// Starts at `comment`, on its replies when it has some.
    init(comments: CommentsController, startingAt comment: Comment, close: @escaping @MainActor () -> Void) {
        self.comments = comments
        self.close = close
        startID = comment.id
        _path = State(initialValue: comment.repliesContinuation == nil ? [] : [comment.id])
    }

    var body: some View {
        HStack(spacing: 0) {
            // The video, left uncovered.
            Spacer(minLength: 0)
            NavigationStack(path: $path) {
                TVCommentsList(
                    comments: comments, startID: startID, noteActivity: noteActivity,
                    openReplies: { path.append($0.id) }
                )
                .onExitCommand { close() }
                .navigationDestination(for: Comment.ID.self) { id in
                    if let comment = comments.comments.first(where: { $0.id == id }),
                        let replies = comments.replies(of: comment)
                    {
                        TVCommentRepliesList(replies: replies, noteActivity: noteActivity)
                    }
                }
            }
            .frame(width: Self.panelWidth)
            // Behind both pages, so it stays put when the replies slide in; out to the screen's
            // top, bottom and right edges.
            .background(.thickMaterial, ignoresSafeAreaEdges: [.vertical, .trailing])
        }
        .onChange(of: path) { noteActivity() }
        .task(id: activity) {
            try? await Task.sleep(for: Self.idleTimeout)
            if !Task.isCancelled { close() }
        }
    }

    private func noteActivity() { activity += 1 }
}

// MARK: - Comments

/// All the video's comments, paged as focus nears the end.
private struct TVCommentsList: View {
    let comments: CommentsController
    let startID: Comment.ID
    let noteActivity: @MainActor () -> Void
    let openReplies: @MainActor (Comment) -> Void
    @FocusState private var focusedID: Comment.ID?
    /// Focus has been put on the comment the panel opened at.
    @State private var focusedStart = false

    var body: some View {
        // The list is lazy: a comment far down has no card until the list is scrolled to it, so
        // the list starts there (`startID`) and focus follows once its card exists. Scrolling
        // only when the list appeared left focus, and so the list, on the first comment.
        TVCommentsPageLayout(title: "Comments", startID: startID) {
            ForEach(comments.comments) { comment in
                TVCommentCard(
                    comment: comment, lineLimit: 4, showsRepliesChevron: true,
                    open: comment.repliesContinuation == nil ? nil : { openReplies(comment) },
                    onSelect: noteActivity
                )
                .focused($focusedID, equals: comment.id)
                .id(comment.id)
                .onAppear {
                    if isNearEnd(comment, of: comments.comments) { comments.loadMore() }
                    if comment.id == startID, !focusedStart {
                        focusedStart = true
                        focusedID = startID
                    }
                }
            }
            TVCommentsStatus(
                isLoading: comments.isLoading, failed: comments.failed, isEmpty: comments.comments.isEmpty,
                emptyText: "No comments", retry: { comments.retry() })
        }
        .defaultFocus($focusedID, startID)
        .onChange(of: focusedID) { noteActivity() }
    }
}

// MARK: - Replies

/// One comment in full, and its replies under it, paged as focus nears the end.
private struct TVCommentRepliesList: View {
    /// Replies sit this far right of the comment they answer.
    static var replyIndent: CGFloat { 40 }

    let replies: CommentRepliesController
    let noteActivity: @MainActor () -> Void
    @FocusState private var focusedID: Comment.ID?

    var body: some View {
        TVCommentsPageLayout(title: "Replies") {
            TVCommentCard(comment: replies.comment, lineLimit: nil, onSelect: noteActivity)
                .focused($focusedID, equals: replies.comment.id)
            ForEach(replies.replies) { reply in
                TVCommentCard(comment: reply, lineLimit: 4, onSelect: noteActivity)
                    .padding(.leading, Self.replyIndent)
                    .focused($focusedID, equals: reply.id)
                    .onAppear {
                        if isNearEnd(reply, of: replies.replies) { replies.loadMore() }
                    }
            }
            TVCommentsStatus(
                isLoading: replies.isLoading, failed: replies.failed, isEmpty: replies.replies.isEmpty,
                emptyText: "No replies", retry: { replies.loadMore() }
            )
            .padding(.leading, Self.replyIndent)
        }
        .defaultFocus($focusedID, replies.comment.id)
        .onChange(of: focusedID) { noteActivity() }
        .task { replies.load() }
    }
}

// MARK: - Shared parts

/// The next page loads when one of the last five cards appears.
private func isNearEnd(_ comment: Comment, of list: [Comment]) -> Bool {
    comment.id == list.dropLast(5).last?.id || comment.id == list.last?.id
}

/// A title over a scrolling column of cards.
private struct TVCommentsPageLayout<Content: View>: View {
    /// The cards' (and the title's) distance from the panel's sides.
    static var inset: CGFloat { 40 }

    let title: LocalizedStringKey
    /// The card the list is scrolled to when it first shows; nil starts at the top.
    let startID: Comment.ID?
    @ViewBuilder let content: () -> Content
    @State private var position: Comment.ID?

    init(title: LocalizedStringKey, startID: Comment.ID? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.startID = startID
        self.content = content
        _position = State(initialValue: startID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, Self.inset)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        content()
                    }
                    .scrollTargetLayout()
                    // Room for a focused card to grow without being cut off.
                    .padding(.horizontal, Self.inset)
                    .padding(.vertical, 30)
                }
                .scrollPosition(id: $position, anchor: .center)
                .onAppear {
                    if let startID { proxy.scrollTo(startID, anchor: .center) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// Loading, failed or empty: below the cards, so focus can still reach it.
private struct TVCommentsStatus: View {
    let isLoading: Bool
    let failed: Bool
    let isEmpty: Bool
    let emptyText: LocalizedStringKey
    let retry: @MainActor () -> Void

    var body: some View {
        if isLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
        } else if failed {
            HStack(spacing: 24) {
                Text("Couldn't load comments.")
                    .foregroundStyle(.secondary)
                Button("Try Again", action: retry)
            }
        } else if isEmpty {
            Text(emptyText)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusable()
        }
    }
}

// MARK: - TVCommentCard

/// A comment as a card: author, age, likes and replies above the text. Select runs `open`, or
/// without one shows a long comment in full.
struct TVCommentCard: View {
    let comment: Comment
    /// Lines of text until expanded; nil for all of it.
    var lineLimit: Int? = 3
    /// A chevron when the comment has replies (and `open` opens them).
    var showsRepliesChevron = false
    var open: (@MainActor () -> Void)?
    /// Every Select, whatever it does.
    var onSelect: @MainActor () -> Void = {}
    @State private var isExpanded = false

    var body: some View {
        Button {
            onSelect()
            if let open { open() } else { isExpanded.toggle() }
        } label: {
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(meta)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(comment.text)
                        .font(.callout)
                        .lineLimit(isExpanded ? nil : lineLimit)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if showsRepliesChevron, comment.repliesContinuation != nil {
                    Image(systemName: AppSymbol.chevronRight)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .buttonStyle(.card)
    }

    private var meta: String {
        var parts = [comment.author]
        if !comment.publishedTime.isEmpty { parts.append(comment.publishedTime) }
        // The parser leaves a count empty when there are none, so nothing is shown for it.
        if !comment.likeCount.isEmpty {
            parts.append(comment.likeCount == "1" ? "1 like" : "\(comment.likeCount) likes")
        }
        if !comment.replyCount.isEmpty {
            parts.append(comment.replyCount == "1" ? "1 reply" : "\(comment.replyCount) replies")
        }
        return parts.joined(separator: " · ")
    }
}
#endif
