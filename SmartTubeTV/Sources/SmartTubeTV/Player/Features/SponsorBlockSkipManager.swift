import AVFoundation
import SmartTubeCore

// MARK: - SponsorBlockDelegate

/// Implemented by PlaybackViewModel to give SponsorBlockSkipManager the minimal
/// cross-boundary surface it needs without taking a direct reference to the full VM.
@MainActor
public protocol SponsorBlockDelegate: AnyObject {
    var settings: AppSettings { get }
    var duration: Double { get }
    func seek(to seconds: Double)
    /// Skips the rest of the video: it ends here.
    func skipToPlaybackEnd()
    /// Goes back to a skipped segment and plays it, also when the skip had ended the video.
    func playSkipped(from seconds: Double)
    func showControls()
    /// Snaps the observable `currentTime` to `seconds` after a seek completes,
    /// so the UI does not flash the pre-seek position while AVPlayer settles.
    func snapCurrentTime(to seconds: Double)
}

// MARK: - SponsorBlockSkipManager

/// Owns the segment state; called from the time observer.
@MainActor
@Observable
public final class SponsorBlockSkipManager {

    // MARK: - State

    public var sponsorSegments: [SponsorSegment] = []
    public var currentToastSegment: SponsorSegment?
    /// The last skip, until the viewer goes back on it.
    public private(set) var skippedRange: SkippedRange?
    /// The skip was just now: the button to go back shows over the video.
    public private(set) var hasJustSkipped = false
    /// The skips the viewer went back on: not skipped again by themselves in this video.
    @ObservationIgnored private var returnedTo: [SkippedRange] = []
    /// True while a skip's seek is in-flight. Guards against the
    /// periodic time observer re-triggering before the seek completes.
    public private(set) var isSkippingSegment: Bool = false
    /// True once an end-of-video segment has ended playback, so the next ticks inside the
    /// same segment do not end it again. Cleared when playback is outside it.
    @ObservationIgnored private var hasEndedPlayback = false

    // MARK: - Dependencies

    @ObservationIgnored public weak var delegate: (any SponsorBlockDelegate)?
    @ObservationIgnored public var player: AVPlayer?

    // MARK: - Init

    public init() {}

    // MARK: - Interface

    /// Returns true if an auto-seek was triggered.
    @discardableResult
    public func checkSponsorSkip(at time: TimeInterval) -> Bool {
        guard let delegate else {
            currentToastSegment = nil
            hasJustSkipped = false
            return false
        }
        let decision = SponsorBlockDecisionEngine.decide(
            at: time,
            segments: sponsorSegments,
            settings: delegate.settings,
            returnedTo: returnedTo,
            isSkipInProgress: isSkippingSegment,
            duration: effectiveDuration(fallback: delegate.duration)
        )
        if case .skipToPlaybackEnd = decision {
        } else {
            hasEndedPlayback = false
            if hasJustSkipped, skippedRange?.isRecent(at: time, for: PlaybackTuning.skipReturnSeconds) != true {
                hasJustSkipped = false
            }
        }
        switch decision {
        case .clearToast:
            currentToastSegment = nil
            return false
        case .showToast(let seg):
            currentToastSegment = seg
            return false
        case .skipToPlaybackEnd(let seg):
            currentToastSegment = nil
            guard !hasEndedPlayback else { return true }
            hasEndedPlayback = true
            endVideo(with: seg)
            return true
        case .skip(let target, let seg):
            currentToastSegment = nil
            skip(seg, to: target)
            return true
        case .none:
            return true
        }
    }

    /// Plays what was just skipped, from its start.
    public func returnToSkipped() {
        guard let range = skippedRange else { return }
        skippedRange = nil
        hasJustSkipped = false
        returnedTo.append(range)
        delegate?.playSkipped(from: range.start)
    }

    /// The Skip button. The viewer can go back on this skip as on an automatic one.
    public func skipToastSegment() {
        guard let seg = currentToastSegment else { return }
        currentToastSegment = nil
        let duration = effectiveDuration(fallback: delegate?.duration ?? 0)
        if duration > 0 && seg.end >= duration - 2.0 {
            endVideo(with: seg)
            return
        }
        skip(seg, to: seg.end)
        delegate?.showControls()
    }

    private func endVideo(with segment: SponsorSegment) {
        let loops = delegate?.settings.whenVideoEnds == .loop
        skippedRange = SkippedRange(
            segment, resumedAt: loops ? 0 : segment.end, endedVideo: !loops, after: skippedRange)
        hasJustSkipped = true
        delegate?.skipToPlaybackEnd()
    }

    /// Time updates wait until the seek is done: they would still be inside the segment.
    private func skip(_ segment: SponsorSegment, to target: Double) {
        skippedRange = SkippedRange(segment, resumedAt: target, after: skippedRange)
        hasJustSkipped = true
        guard let player else { return }
        isSkippingSegment = true
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600)
        ) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if finished { self.delegate?.snapCurrentTime(to: target) }
                try? await Task.sleep(nanoseconds: 200_000_000)
                self.isSkippingSegment = false
            }
        }
    }

    /// The item's duration, or `fallback` while the item has none: an item that is still
    /// loading or a live stream reports NaN, not nil.
    private func effectiveDuration(fallback: Double) -> Double {
        guard let seconds = player?.currentItem?.duration.seconds, seconds.isFinite else { return fallback }
        return seconds
    }
}
