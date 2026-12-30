// MARK: - SponsorBlockDecisionEngine
//
// Pure "what should happen at this playback time" decision logic, used by
// SponsorBlockSkipManager, which keeps the seeking, logging and
// async-confirmation plumbing.

/// What `SponsorBlockDecisionEngine.decide(...)` says should happen at the
/// current playback time.
public enum SponsorSkipDecision: Equatable {
    case clearToast
    case showToast(SponsorSegment)
    case skip(to: Double, segment: SponsorSegment)
    case skipToPlaybackEnd(segment: SponsorSegment)
    /// A skip segment is active but a skip is already in flight — do nothing.
    case none
}

public enum SponsorBlockDecisionEngine {
    /// `duration <= 0` means unknown duration and disables the end-of-video case.
    /// `returnedTo`: the skips the viewer went back on. Their segments play, with a Skip button.
    public static func decide(
        at time: Double,
        segments: [SponsorSegment],
        settings: AppSettings,
        returnedTo: [SkippedRange] = [],
        isSkipInProgress: Bool,
        duration: Double
    ) -> SponsorSkipDecision {
        guard settings.sponsorBlockEnabled else { return .clearToast }
        func action(for segment: SponsorSegment) -> AppSettings.SponsorBlockAction {
            let action = settings.sponsorAction(for: segment.category)
            return action == .skip && returnedTo.contains { $0.overlaps(segment) } ? .showToast : action
        }
        // Overlapping segments: a skip wins over a toast (the furthest skip first), so a sponsor
        // inside a self-promo segment set to toast is still skipped.
        func rank(_ segment: SponsorSegment) -> Int {
            switch action(for: segment) {
            case .skip: 2
            case .showToast: 1
            case .nothing: 0
            }
        }
        let matching = segments.filter { time >= $0.start && time < $0.end }
        guard let seg = matching.max(by: { (rank($0), $0.end) < (rank($1), $1.end) }) else {
            return .clearToast
        }
        switch action(for: seg) {
        case .skip:
            guard !isSkipInProgress else { return .none }
            if duration > 0 && seg.end >= duration - 2.0 {
                return .skipToPlaybackEnd(segment: seg)
            }
            return .skip(to: seg.end, segment: seg)
        case .showToast:
            return .showToast(seg)
        case .nothing:
            return .clearToast
        }
    }
}
