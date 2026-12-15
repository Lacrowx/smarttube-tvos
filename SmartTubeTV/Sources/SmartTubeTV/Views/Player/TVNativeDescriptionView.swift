import SmartTubeCore
import SwiftUI

/// The player's Description tab, on a glass panel: the title, channel and the video's facts
/// (views, upload date, length, likes), then the description. The header and each paragraph
/// take focus, so Down and Up (or a swipe) scroll through a long description.
struct TVNativeDescriptionView: View {
    let text: String
    let vm: PlaybackViewModel

    private static let cornerRadius: CGFloat = 40

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // Read from the view model so the facts (a vote, the upload date from the
                // watch page) update the tab in place.
                TVNativeDescriptionHeader(vm: vm)
                    .focusable()
                ForEach(Array(DescriptionBlocks.split(text).enumerated()), id: \.offset) { _, block in
                    Text(block)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .focusable()
                }
            }
            .padding(40)
        }
        .scrollIndicators(.hidden)
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .frame(height: TVNativeInfoPanel.height)
    }
}

/// Title, channel, and a row of facts: views, upload date, length, likes.
private struct TVNativeDescriptionHeader: View {
    let vm: PlaybackViewModel

    /// The details from the player response, else the card the video was opened from.
    private var video: Video? { vm.playerInfo?.video ?? vm.currentVideo }
    private var isLive: Bool { video?.isLive == true || vm.currentVideo?.isUpcoming == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !vm.displayTitle.isEmpty {
                Text(vm.displayTitle)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
            }
            if let channel = video?.channelTitle, !channel.isEmpty {
                Text(channel)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 36) {
                if let views = video?.viewCount ?? vm.currentVideo?.viewCount {
                    Label("\(views.formatted(.number.locale(.appLanguage))) views", systemImage: AppSymbol.views)
                }
                if let published {
                    Label(published, systemImage: AppSymbol.published)
                }
                if !isLive, let duration = video?.duration, duration > 0 {
                    Label(formatDuration(duration), systemImage: AppSymbol.clock)
                }
                if let likes = vm.voteCounts?.likes {
                    Label("\(likes.formatted(.number.locale(.appLanguage))) likes", systemImage: AppSymbol.thumbsUp)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "17 years ago". Only the age: the date usually comes from YouTube's own "17 years ago",
    /// so a calendar date would claim a precision it doesn't have.
    private var published: String? {
        guard !isLive else { return nil }
        let current = vm.currentVideo
        if let text = current?.publishedTimeText, !text.isEmpty { return text }
        return (current?.publishedAt ?? vm.publishedAt).flatMap { VideoAge.label(publishedAt: $0) }
    }
}

/// Cuts a description into the pieces the Description tab focuses one at a time.
enum DescriptionBlocks {
    /// The most lines in one piece, so a piece never outgrows the panel and hides its end.
    static let maxLines = 6

    /// Paragraphs (split at blank lines), each cut into pieces of at most `maxLines` lines.
    static func split(_ text: String) -> [String] {
        var blocks: [String] = []
        var paragraph: [Substring] = []
        func flush() {
            for start in stride(from: 0, to: paragraph.count, by: maxLines) {
                blocks.append(paragraph[start..<min(start + maxLines, paragraph.count)].joined(separator: "\n"))
            }
            paragraph.removeAll()
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.allSatisfy(\.isWhitespace) {
                flush()
            } else {
                paragraph.append(line)
            }
        }
        flush()
        return blocks
    }
}
