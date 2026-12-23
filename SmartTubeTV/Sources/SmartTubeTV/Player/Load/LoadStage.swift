import SmartTubeCore

// MARK: - What a load tries, one after the other
//
// Every load, also a reload, is a list of stages. It goes through them until one plays the video, by what becomes of
// each and not by the clock.

enum LoadStage: Hashable {
    /// SABR streams, as long as they cost neither quality nor the language picked in Settings.
    case sabrFirst
    /// After a stream that failed on a network YouTube refuses: what the TV sign-in still gets.
    case tvSignInIfBlocked
    /// The regular request's answer: the chosen codec's files, else its own stream.
    case regularAnswer
    /// The chosen codec's files alone.
    case codecFiles
    /// `FallbackCascade`.
    case otherClients
    /// Files of the TV sign-in, for videos no other client has.
    case tvSignInFiles
    /// The SABR streams `sabrFirst` left out.
    case sabrLast

    static let newVideo = [sabrFirst, regularAnswer] + backup
    static let backup = [otherClients, tvSignInFiles, sabrLast]
    /// What is left once YouTube refuses this network: every other request could extend the block.
    static let onBlockedNetwork = [tvSignInFiles, sabrLast]

    /// After the stream of `route` failed: its kind of stream first, so the reload keeps the quality.
    static func reload(after route: PlaybackRoute?) -> [LoadStage] {
        guard case .sabr = route?.stream else { return [codecFiles] + backup }
        return [sabrFirst, tvSignInIfBlocked, codecFiles] + backup
    }
}

/// What became of a stage.
enum StageOutcome {
    /// Its stream plays, or is on its way and reloads the video itself when it fails.
    case plays
    case goesOn
    /// YouTube refuses this network.
    case blocked(any Error)
    /// No other stage can play the video either; nil when there is nothing to show about it.
    case ends((any Error)?)

    init(plays: Bool) { self = plays ? .plays : .goesOn }
}

extension PlaybackViewModel {
    /// Goes through `stages` until one plays the video, and shows the error when none does.
    /// - Parameter prefetched: the first client's answer.
    func tryStages(_ stages: [LoadStage], prefetched: PlayerInfo? = nil, for load: PlaybackSession) async {
        var stages = stages[...]
        var block: (any Error)?
        while let stage = stages.popFirst() {
            let outcome = await attempt(stage, prefetched: prefetched, isBlocked: block != nil, for: load)
            // A reload that took over still shows this load: its spinner and error are that one's now.
            guard !Task.isCancelled else { return }
            switch outcome {
            case .plays: return
            case .goesOn: break
            case .blocked(let error):
                block = error
                stages = LoadStage.onBlockedNetwork[...]
            case .ends(let error): return end(load, showing: error)
            }
        }
        load.logStep("❌ nothing plays \(load.video.id)", failed: true)
        end(load, showing: block ?? APIError.unavailable(String(localized: "Unable to play this video")))
    }

    private func end(_ load: PlaybackSession, showing error: (any Error)?) {
        if let error { load.error = error }
        load.isLoading = false
    }

    private func attempt(
        _ stage: LoadStage, prefetched: PlayerInfo?, isBlocked: Bool, for load: PlaybackSession
    ) async -> StageOutcome {
        guard !Task.isCancelled else { return .ends(nil) }
        switch stage {
        case .sabrFirst: return StageOutcome(plays: await playSABRFirst(for: load, prefetched: prefetched))
        case .tvSignInIfBlocked:
            guard hasAuthToken, await preloadCache.isPausedForNetworkBlock else { return .goesOn }
            if await playWithTVSignIn(load, as: .tvSignIn) { return .plays }
            return StageOutcome(plays: await playSABRLast(from: [.tvSignIn], for: load))
        case .regularAnswer: return await playRegularAnswer(prefetched: prefetched, for: load)
        case .codecFiles:
            // They are VisionOS's, unless the network is blocked.
            guard !load.failures.refusedSources.contains(.visionOS) || load.signedInWithoutHLS else { return .goesOn }
            return StageOutcome(plays: await tryTVPreferredCodecPlayback(for: load))
        case .otherClients: return await askOtherClients(for: load)
        case .tvSignInFiles:
            return StageOutcome(
                plays: await playWithTVSignIn(load, as: isBlocked ? .tvSignIn : .tvSignInAsLastResort))
        case .sabrLast:
            return StageOutcome(
                plays: await playSABRLast(from: isBlocked ? [.tvSignIn] : SABRSource.allCases, for: load))
        }
    }
}
