/// What failed or was refused in a load so far. Its reloads go by it, so they keep it.
struct LoadFailures {
    /// The clients whose SABR stream failed while it played: they come after everything else.
    private(set) var sabrSources: Set<SABRSource> = []
    /// The clients whose files the CDN kept refusing mid-play, even after a reload with fresh URLs, or whose request
    /// YouTube refused: the load asks the others.
    private(set) var refusedSources: Set<FallbackSource> = []
    /// Whose surround sound failed mid-play once.
    private(set) var surroundSoundSource: SurroundSoundSource?
    /// The video's surround sound keeps failing: its reloads play in stereo.
    private(set) var refusesSurroundSound = false
    /// The clients whose files failed mid-play once.
    private var failedSources: Set<FallbackSource> = []

    /// The stream of `route` failed while it played. A client failing again after a reload with fresh URLs is
    /// refused for the rest of the load: some videos' files are refused for a while, and another client's may play.
    /// So is the video's surround sound.
    /// - Parameter isSound: the sound failed, not the picture.
    /// - Returns: what the reload does without from now on.
    mutating func noteMidPlay(_ route: PlaybackRoute?, isSound: Bool) -> String? {
        if route?.playsSurroundSound == true { return noteSurroundSound(from: .tvSignIn) }
        if case .sabr(let source, let sound) = route?.stream {
            if let sound, isSound { return noteSurroundSound(from: sound) }
            sabrSources.insert(source)
        }
        guard let source = route?.answeringSource, !failedSources.insert(source).inserted else { return nil }
        refusedSources.insert(source)
        return source.profile.name
    }

    private mutating func noteSurroundSound(from source: SurroundSoundSource) -> String? {
        refusesSurroundSound = surroundSoundSource != nil
        surroundSoundSource = source
        return refusesSurroundSound ? "surround sound" : nil
    }

    /// YouTube refused `source`'s request.
    mutating func noteRefusal(of source: FallbackSource) { refusedSources.insert(source) }

    /// The stream plays without its surround sound, but not with it.
    mutating func noteOnlyStereoPlays() { refusesSurroundSound = true }
}
