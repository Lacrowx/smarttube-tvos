import Foundation

/// What the player makes of a video's end cards. They aren't drawn where the creator placed
/// them, over the video: once the end screen starts they show together in one bubble in a corner,
/// with a line around it that runs down until the next video plays.
public enum EndScreen {
    /// What choosing a card opens.
    public enum Target: Equatable, Sendable {
        case video(id: String)
        case playlist(id: String)
    }

    /// nil for a card the player doesn't offer: a link (tvOS has no browser), a channel or
    /// subscribe card (the player's Go to Channel button already opens the creator's channel), or
    /// a card without its target.
    public static func target(of card: EndCard) -> Target? {
        switch card.style {
        case .video: card.videoId.map { .video(id: $0) }
        case .playlist: card.playlistId.map { .playlist(id: $0) }
        case .channel, .subscribe, .link, .unknown: nil
        }
    }

    /// The cards the player offers, in the order the creator gave.
    public static func offered(_ cards: [EndCard]) -> [EndCard] {
        cards.filter { target(of: $0) != nil }
    }

    /// The offered cards once the end screen has started at `time`; empty before.
    public static func cards(_ cards: [EndCard], at time: TimeInterval) -> [EndCard] {
        let offered = offered(cards)
        guard let start = window(of: offered)?.lowerBound, time >= start else { return [] }
        return offered
    }

    /// How much of the wait for the next video is left, from 1 at the end screen's start to 0:
    /// the rest of the video, then the Up Next countdown (`upNextSeconds`, 0 when nothing counts
    /// down). `upNextLeft` is the countdown's seconds left once it runs.
    public static func remainingFraction(
        of cards: [EndCard], at time: TimeInterval, duration: TimeInterval, upNextSeconds: TimeInterval,
        upNextLeft: TimeInterval?
    ) -> Double {
        guard let start = window(of: offered(cards))?.lowerBound else { return 0 }
        let total = max(duration - start, 0) + upNextSeconds
        guard total > 0 else { return 0 }
        let left = max(duration - max(time, start), 0) + (upNextLeft ?? upNextSeconds)
        return min(max(left / total, 0), 1)
    }

    /// From the first card's start to the last card's end, in seconds.
    private static func window(of offered: [EndCard]) -> ClosedRange<TimeInterval>? {
        guard let startMs = offered.map(\.startMs).min(), let endMs = offered.map(\.endMs).max(),
            endMs >= startMs
        else { return nil }
        return TimeInterval(startMs) / 1000...TimeInterval(endMs) / 1000
    }
}
