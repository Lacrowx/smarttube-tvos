import AVFoundation

/// The TV's change to the mode an item asks for (Match Content): picture and sound are gone while it
/// lasts.
struct DisplaySwitch: Sendable {
    var isPending: @MainActor @Sendable (AVPlayerItem?) -> Bool = {
        PlayerDisplayMatcher.shared.isSwitchPending(for: $0?.asset)
    }

    /// How far the request for the mode has come.
    enum Request: Equatable {
        case beingWorkedOut
        case sent(at: ContinuousClock.Instant)
        /// The TV was asked for the same before.
        case unchanged

        func isPending(tvIsSwitching: Bool, now: ContinuousClock.Instant) -> Bool {
            switch self {
            case .beingWorkedOut: true
            // tvOS can report the switch a moment after the request.
            case .sent(let time): tvIsSwitching || now - time < PlaybackTuning.displaySwitchReportDelay
            case .unchanged: tvIsSwitching
            }
        }
    }
}

extension PlaybackViewModel {
    /// Returns once the TV has switched to the mode of the load's item, so the video's first seconds
    /// aren't lost, or after `PlaybackTuning.displaySwitchDeadline`.
    func displaySwitchEnds(for load: PlaybackSession) async {
        let clock = environment.clock
        let deadline = clock.now() + PlaybackTuning.displaySwitchDeadline
        while load.isCurrent, environment.displaySwitch.isPending(player.currentItem), clock.now() < deadline {
            await clock.sleep(PlaybackTuning.displaySwitchPollInterval)
        }
    }
}
