import SmartTubeCore

// MARK: - When a sign-in would help
//
// YouTube's check of a blocked network asks for nothing but a sign-in. The player asks for one only
// once no route is left that keeps the video's picture and sound.

/// Why the player asks for a sign-in.
enum SignInReason: Hashable, Sendable {
    /// Nothing plays the video.
    case toPlay
    /// The video plays, but with less than its picture or sound.
    case fullQuality
}

/// What a network block keeps from a load.
struct BlockLosses: Equatable {
    enum Part { case uhdPicture, surroundSound }

    /// What YouTube refused to one of the load's requests; another may still have got it.
    var refused: Set<Part> = []
    /// The stream that plays lacks some of it.
    var showInStream = false
}

extension PlaybackViewModel {
    /// Why signing in, or in again, would help the current video; nil when it wouldn't.
    var signInReason: SignInReason? {
        guard !hasAuthToken || signInWasRefused else { return nil }
        if case .ipBlocked? = session.error as? APIError { return .toPlay }
        return session.blockLosses.showInStream ? .fullQuality : nil
    }

    /// Plays the current video again where it was, with the sign-in the user has just made.
    func playAgain(signedInWith token: String?) async {
        guard let video = currentVideo else { return }
        updateAuthToken(token)
        // `updateAuthToken` doesn't wait for this, but the load's requests need the token.
        await api.setAuthToken(token)
        guard currentVideo?.id == video.id else { return }
        reloadWhereItWas(video)
    }

    /// Notes what the stream that starts playing lacks because of a network block.
    func noteBlockLosses(of load: PlaybackSession) {
        guard let route = load.route else { return }
        let refused = load.blockLosses.refused
        load.blockLosses.showInStream =
            refused.contains(.surroundSound) && !route.hasSurroundSound
            || refused.contains(.uhdPicture) && route.stopsAtHD && !route.audioOnly && offersUHD(load)
        if load.blockLosses.showInStream { load.logStep("⚠️ the network block costs quality") }
    }

    /// Whether the load's answer lists a picture above 1080p that would be played.
    func offersUHD(_ load: PlaybackSession) -> Bool { load.playerInfo.map { offersUHD($0, for: load) } ?? false }

    func offersUHD(_ info: PlayerInfo, for load: PlaybackSession) -> Bool {
        let conditions = planConditions(for: load)
        let height = info.formats.map(\.nominalHeight).max() ?? 0
        return min(height, conditions.compositionHeight) > 1080
    }

    /// Whether `error` says that YouTube doesn't accept the sign-in, rather than that the request failed.
    static func refusesSignIn(_ error: any Error) -> Bool {
        switch error as? APIError {
        case .ipBlocked, .signInRequired, .notAuthenticated, .httpError(401), .httpError(403): true
        default: false
        }
    }
}
