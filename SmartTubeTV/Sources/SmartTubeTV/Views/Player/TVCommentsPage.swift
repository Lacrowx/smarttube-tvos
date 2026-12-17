import SmartTubeCore
import SwiftUI

// MARK: - TVCommentsPage
//
// A video's comments in a floating glass panel on the right, beside the playing video. Opened
// from the transport bar's Comments button. Selecting a comment with replies opens them; Back
// returns to the comments, then to the video. So does `idleTimeout` without input.

struct TVCommentsPage: View {
    /// Closes the page after this long without a press or a focus move.
    static let idleTimeout: Duration = .seconds(20)
    /// The panel's width; the safe area insets it from the screen's edges.
    static let panelWidth: CGFloat = 760
    static let cornerRadius: CGFloat = 40

    let comments: CommentsController
    let videoId: String
    let close: @MainActor () -> Void
    private let startID: Comment.ID?
    /// The comments whose replies are open (one at most).
    @State private var path: [Comment.ID]
    /// Bumped by every press and focus move; restarts the idle timer.
    @State private var activity = 0

    /// Starts at `comment`, on its replies when it has some; nil starts at the top.
    init(
        comments: CommentsController, videoId: String, startingAt comment: Comment?,
        close: @escaping @MainActor () -> Void
    ) {
        self.comments = comments
        self.videoId = videoId
        self.close = close
        startID = comment?.id
        _path = State(initialValue: comment.flatMap { $0.repliesContinuation == nil ? nil : [$0.id] } ?? [])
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
            // Behind both pages, so it stays put when the replies slide in.
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        }
        .task { comments.load(videoId: videoId) }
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
    let startID: Comment.ID?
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
                TVCommentRow(
                    comment: comment, lineLimit: 4,
                    open: comment.repliesContinuation == nil ? nil : { @MainActor in openReplies(comment) },
                    noteActivity: noteActivity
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
            TVCommentRow(comment: replies.comment, lineLimit: nil, noteActivity: noteActivity)
                .focused($focusedID, equals: replies.comment.id)
            ForEach(replies.replies) { reply in
                TVCommentRow(comment: reply, lineLimit: 4, noteActivity: noteActivity)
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
                .padding(.top, Self.inset)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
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
            // Focusable so Back reaches the page's own close while nothing else is there.
            ProgressView()
                .frame(maxWidth: .infinity)
                .focusable()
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

// MARK: - TVCommentRow

/// A comment as a row on the panel's glass: avatar, author and age, the text, then likes and
/// replies. Select runs `open`, or without one shows a long comment in full. The focused row sits
/// on a white platter with black text, like Settings rows.
private struct TVCommentRow: View {
    static var avatarSize: CGFloat { 56 }

    let comment: Comment
    /// Lines of text until expanded; nil for all of it.
    var lineLimit: Int? = 4
    /// Opens the comment's replies; nil when it has none.
    var open: (@MainActor () -> Void)?
    /// Every Select, whatever it does, and every focus move inside the comment.
    var noteActivity: @MainActor () -> Void = {}
    @State private var isExpanded = false
    @State private var isPressed = false
    @State private var stopCount = 1
    @FocusState private var focusedStop: Int?

    private var isFocused: Bool { focusedStop != nil }
    /// A card taller than the panel would grow by more than the gap to its neighbours.
    private var focusedScale: CGFloat { stopCount > 1 ? 1 : 1.02 }

    var body: some View {
        card
            .foregroundStyle(isFocused ? Color.black : Color.primary)
            .background(
                isFocused ? Color.white : Color.clear,
                in: RoundedRectangle(cornerRadius: 24, style: .continuous)
            )
            .accessibilityHidden(true)
            .onGeometryChange(for: Int.self) {
                CommentFocusStops.count(forHeight: $0.size.height)
            } action: {
                stopCount = $0
            }
            .overlay { focusStops }
            .scaleEffect(isPressed ? 0.98 : (isFocused ? focusedScale : 1))
            .shadow(color: .black.opacity(isFocused ? 0.3 : 0), radius: 18, y: 10)
            .animation(.easeOut(duration: 0.15), value: isFocused)
            .onChange(of: focusedStop) { noteActivity() }
    }

    /// The buttons that take the focus, one below the other over the whole card: Down and Up (or
    /// a swipe) scroll from one to the next. With a single one, a comment taller than the panel
    /// left focus nowhere to go, and its end out of reach.
    private var focusStops: some View {
        VStack(spacing: 0) {
            ForEach(0..<stopCount, id: \.self) { stop in
                Button(action: select) { Color.clear.contentShape(Rectangle()) }
                    .buttonStyle(TVCommentStopStyle(isPressed: $isPressed))
                    .focused($focusedStop, equals: stop)
                    .accessibilityLabel([comment.author, comment.text].joined(separator: ", "))
            }
        }
    }

    private func select() {
        noteActivity()
        if let open {
            open()
        } else {
            // Collapsing removes the stops further down, and focus with them.
            focusedStop = 0
            isExpanded.toggle()
        }
    }

    private var card: some View {
        HStack(alignment: .top, spacing: 20) {
            avatar
            VStack(alignment: .leading, spacing: 6) {
                authorAndAge
                Text(comment.text)
                    .font(.callout)
                    .lineLimit(isExpanded ? nil : lineLimit)
                    .multilineTextAlignment(.leading)
                if let counts = comment.countsLine {
                    HStack(spacing: 6) {
                        Text(counts)
                        if open != nil { Image(systemName: AppSymbol.chevronRight) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var avatar: some View {
        AsyncImage(url: comment.authorAvatarURL) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Circle().fill(.quaternary)
        }
        .frame(width: Self.avatarSize, height: Self.avatarSize)
        .clipShape(Circle())
    }

    private var authorAndAge: some View {
        HStack(spacing: 10) {
            Text(comment.author).fontWeight(.semibold)
            if !comment.publishedTime.isEmpty {
                Text(comment.publishedTime).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .lineLimit(1)
    }
}

/// How many focus stops a comment's card gets.
enum CommentFocusStops {
    /// A little less than the list shows at once (about 840 points): a stop always fits, and the
    /// next one never does, so every press scrolls by most of a page.
    static let maxHeight: CGFloat = 700

    static func count(forHeight height: CGFloat) -> Int {
        max(1, Int((height / maxHeight).rounded(.up)))
    }
}

/// Invisible: the card under the button shows its focus and its press.
private struct TVCommentStopStyle: ButtonStyle {
    @Binding var isPressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { isPressed = configuration.isPressed }
    }
}
