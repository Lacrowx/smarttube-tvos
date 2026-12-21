import SmartTubeCore

// MARK: - Surround sound
//
// The answers whose streams the app plays have stereo sound. The TV sign-in's answer also lists a
// video's surround sound (Dolby Digital Plus and Dolby Digital, 5.1), which the AV1 and WebM
// routes play beside its video files. Its request runs alongside the regular one.

/// What the TV sign-in's request for the video's surround sound got.
enum SurroundSoundAnswer: Sendable {
    /// The answer lists surround sound; its files are solved.
    case surround(PlayerInfo)
    /// The answer has stereo sound only, or is dubbed, which plays in stereo. Its files aren't solved, so
    /// the video doesn't wait for the player script; after a network block `solve` gets them instead of
    /// a second request.
    case stereo(TVSignInIdentity, solve: @MainActor @Sendable () async -> PlayerInfo?)
    /// `identity` got no answer, or none whose files can be played.
    case failed(TVSignInIdentity)
}

extension PlaybackViewModel {
    /// The most audio channels to play: the output's with Surround Sound on, else stereo.
    var audioChannels: Int { settings.surroundSound ? environment.audioOutput.channels() : 2 }

    /// Whether the load asks the TV sign-in for the video's surround sound: the output plays it,
    /// there is a sign-in, and a codec the AV1 and WebM routes play is chosen.
    private var asksForSurroundSound: Bool {
        audioChannels > 2 && hasAuthToken && !tvCodecPlaybackOrder.isEmpty
    }

    /// Starts the TV sign-in's request for `trySurroundSound`, so it runs alongside the regular one.
    func startSurroundSoundFetch(for load: PlaybackSession) {
        load.forgetSurroundSoundAnswer()
        guard asksForSurroundSound else { return }
        load.surroundSoundFetch = surroundSoundFetch(for: load)
    }

    /// Plays the video's surround sound from the TV sign-in's answer. False when the video or the
    /// output has none, its answer takes too long, or its streams don't play: the other answers'
    /// streams play then.
    /// - Parameter regular: the answer whose stereo streams play otherwise.
    func trySurroundSound(
        for load: PlaybackSession, beside regular: PlayerInfo?, order: [AppSettings.TVVideoCodec]
    ) async -> Bool {
        guard !load.refusesSurroundSound else { return false }
        let fetch = load.surroundSoundFetch ?? (asksForSurroundSound ? surroundSoundFetch(for: load) : nil)
        load.surroundSoundFetch = fetch
        guard let fetch, case .surround(let info)? = await inTime(fetch, for: load), !Task.isCancelled
        else { return false }
        return await play(
            StreamPlan(
                surroundSound: info, beside: regular, codecs: order, conditions: planConditions(for: load)),
            for: load)
    }

    /// `fetch`'s answer, or nil once `PlaybackTuning.surroundSoundDeadline` has passed. The fetch goes
    /// on: after a network block its answer is still needed.
    private func inTime(
        _ fetch: Task<SurroundSoundAnswer?, Never>, for load: PlaybackSession
    ) async -> SurroundSoundAnswer? {
        let (answers, continuation) = AsyncStream.makeStream(of: SurroundSoundAnswer?.self)
        let answer = Task {
            continuation.yield(await fetch.value)
            continuation.finish()
        }
        let deadline = Task { [clock = environment.clock] in
            await clock.sleep(PlaybackTuning.surroundSoundDeadline)
            guard !Task.isCancelled else { return }
            load.logStep("[surround] no answer in time — playing stereo")
            continuation.finish()
        }
        defer {
            answer.cancel()
            deadline.cancel()
        }
        for await answer in answers { return answer }
        return nil
    }

    private func surroundSoundFetch(for load: PlaybackSession) -> Task<SurroundSoundAnswer?, Never> {
        let channels = audioChannels
        return Task {
            // Every extra request from a blocked network can extend the block; the TV sign-in's
            // answer after a block plays surround sound too.
            guard await !preloadCache.isPausedForNetworkBlock else { return nil }
            let answer = await fetchSurroundSoundWithTVSignIn(videoId: load.video.id)
            let found = if case .surround = answer { "yes" } else { "none" }
            load.logStep("[surround] output of up to \(channels) channels; surround sound: \(found)")
            return answer
        }
    }
}
