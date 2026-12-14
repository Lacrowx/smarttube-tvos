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
    /// True while a SponsorBlock auto-skip seek is in-flight. Guards against the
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

    /// A new video: the last one's segments, toast and skip in progress go.
    public func reset() {
        sponsorSegments = []
        currentToastSegment = nil
        isSkippingSegment = false
        hasEndedPlayback = false
    }

    /// Returns true if an auto-seek was triggered.
    /// Returns true if an auto-seek was triggered.
    @discardableResult
    public func checkSponsorSkip(at time: TimeInterval) -> Bool {
        guard let delegate else {
            currentToastSegment = nil
            return false
        }
        let decision = SponsorBlockDecisionEngine.decide(
            at: time,
            segments: sponsorSegments,
            settings: delegate.settings,
            isSkipInProgress: isSkippingSegment,
            duration: effectiveDuration(fallback: delegate.duration)
        )
        if case .skipToPlaybackEnd = decision {} else { hasEndedPlayback = false }
        switch decision {
        case .clearToast:
            currentToastSegment = nil
            return false
        case .showToast(let seg):
            currentToastSegment = seg
            return false
        case .skipToPlaybackEnd:
            currentToastSegment = nil
            guard !hasEndedPlayback else { return true }
            hasEndedPlayback = true
            delegate.skipToPlaybackEnd()
            return true
        case .skip(let target, _):
            currentToastSegment = nil
            isSkippingSegment = true
            guard let player else { return true }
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
            return true
        case .none:
            return true
        }
    }

    public func skipToastSegment() {
        guard let seg = currentToastSegment else { return }
        currentToastSegment = nil
        let duration = effectiveDuration(fallback: delegate?.duration ?? 0)
        if duration > 0 && seg.end >= duration - 2.0 {
            delegate?.skipToPlaybackEnd()
            return
        }
        delegate?.seek(to: seg.end)
        delegate?.showControls()
    }

    /// The item's duration, or `fallback` while the item has none: an item that is still
    /// loading or a live stream reports NaN, not nil.
    private func effectiveDuration(fallback: Double) -> Double {
        guard let seconds = player?.currentItem?.duration.seconds, seconds.isFinite else { return fallback }
        return seconds
    }
}
