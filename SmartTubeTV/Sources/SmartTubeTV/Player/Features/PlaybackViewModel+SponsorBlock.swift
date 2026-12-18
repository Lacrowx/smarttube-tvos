import AVFoundation
import SmartTubeCore
import os

// MARK: - SponsorBlock (thin wrapper — logic lives in SponsorBlockSkipManager)

extension PlaybackViewModel {

    @discardableResult
    public func checkSponsorSkip(at time: TimeInterval) -> Bool {
        session.sponsorBlock.checkSponsorSkip(at: time)
    }

    public func skipToastSegment() {
        session.sponsorBlock.skipToastSegment()
    }
}
