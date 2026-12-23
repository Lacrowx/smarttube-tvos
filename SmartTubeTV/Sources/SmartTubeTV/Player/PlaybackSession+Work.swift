import AVFoundation

extension PlaybackSession {
    /// What a load has running at most one of: starting another ends it.
    enum Work: CaseIterable {
        /// The load itself (`loadAsync`).
        case load
        /// The fallback cascade or a reload.
        case retry
        /// The AndroidVR upgrade after the Android progressive file started.
        case upgrade
        /// The second loading phase: related videos, end cards, tracking URLs, neighbour prefetch.
        case phase2
        /// Fetches AndroidVR's answer after the progressive file started, or pre-warms the tracks
        /// of the preferred quality.
        case prefetch
        /// Waits for what becomes of the item a route put in the player and went on
        /// (`PlaybackViewModel.install(_:for:startupBuffer:adopt:then:)`).
        case itemOutcome
        /// Watches for the duration of an HLS item that has none yet when it is ready.
        case duration
        /// Watches the playing item for stalls (`PlaybackViewModel.observeStalls(of:for:)`).
        case stalls
        /// Cuts the quality menu to what the HLS stream has.
        case menu
        /// Plays the files of a picked quality.
        case qualitySwitch
        /// Swaps to the audio stream after audio-only was turned on.
        case audioOnly

        /// Goes on while a page covers the player: it starts no playback.
        var goesOnUnderPage: Bool {
            switch self {
            case .phase2, .duration, .stalls, .menu: true
            case .load, .retry, .upgrade, .prefetch, .itemOutcome, .qualitySwitch, .audioOnly: false
            }
        }
    }
}

extension PlaybackSession {
    /// Waits for what becomes of `item`, which the player got for this load.
    func outcome(of item: AVPlayerItem, in environment: PlaybackEnvironment) async -> InstallOutcome {
        let silence = stream?.item === item ? stream?.helper?.silence : nil
        return await environment.outcome(of: item, silence: silence) { isCurrent }
    }
}
