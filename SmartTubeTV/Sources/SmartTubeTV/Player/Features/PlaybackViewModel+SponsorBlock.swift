import AVFoundation
import SmartTubeCore
import os

// MARK: - SponsorBlock (thin wrapper — logic lives in SponsorBlockSkipManager)

/// The button for a SponsorBlock segment; Select on the remote presses it.
enum SegmentButton: Equatable {
    /// Skips the segment that plays.
    case skip
    /// Goes back to the segment that was just skipped.
    case goBack
}

extension PlaybackViewModel {
    /// Going back comes first: it is there for a few seconds only. After a skip that ended the
    /// video it waits until the Up Next card and the end cards are gone.
    var segmentButton: SegmentButton? {
        if session.sponsorBlock.hasJustSkipped, let skipped = session.sponsorBlock.skippedRange, upNext == nil,
            !skipped.endedVideo || (videoEnded && endScreenCards.isEmpty)
        {
            return .goBack
        }
        return currentToastSegment == nil ? nil : .skip
    }

    /// The transport bar has a button to go back to the last skip, for longer than the one over the video.
    var canReturnToSkipped: Bool { session.sponsorBlock.skippedRange != nil }

    func press(_ button: SegmentButton) {
        switch button {
        case .skip: skipToastSegment()
        case .goBack: session.sponsorBlock.returnToSkipped()
        }
    }

    public func playSkipped(from seconds: Double) {
        cancelUpNext()
        videoEnded = false
        seek(to: seconds)
        player.rate = Float(effectivePlaybackSpeed)
        isPlaying = true
        updateNowPlayingPlayback()
    }

    @discardableResult
    public func checkSponsorSkip(at time: TimeInterval) -> Bool {
        session.sponsorBlock.checkSponsorSkip(at: time)
    }

    public func skipToastSegment() {
        session.sponsorBlock.skipToastSegment()
    }
}
