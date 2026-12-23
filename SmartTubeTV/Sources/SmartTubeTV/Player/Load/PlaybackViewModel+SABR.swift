import SmartTubeCore

// MARK: - SABR streams
//
// YouTube's own way of streaming, which needs no address for a file: what is left when no other stream plays.

extension PlaybackViewModel {
    /// The version of YouTube's TV app that last got a stream, for the rest of the app's run.
    static var tvAppVersion = InnerTubeClients.TV.version

    /// Replaces a SABR stream that failed while it played.
    func playSABRAgain(for load: PlaybackSession) async -> Bool {
        // Every other request from a blocked network can extend the block.
        let isBlocked = await preloadCache.isPausedForNetworkBlock
        return await playSABR(from: isBlocked && hasAuthToken ? [.tvSignIn] : SABRSource.allCases, for: load)
    }

    /// Clients whose stream failed while it played come last. Returns whether a stream started.
    func playSABR(from sources: [SABRSource], for load: PlaybackSession) async -> Bool {
        let sources = sources.filter { $0 != .tvSignIn || hasAuthToken }
        let failed = load.sabrSourcesFailedMidPlay
        let deadline = environment.clock.now() + PlaybackTuning.sabrDeadline
        // The TV sign-in's stream has the surround sound itself.
        let sound = sources.contains { $0 != .tvSignIn } ? sabrSurroundSound(for: load) : nil
        defer { sound?.cancel() }
        let others = sources.filter { !failed.contains($0) }
        if await playSABR(from: others, with: sound, until: deadline, for: load) { return true }
        return await playSABR(from: sources.filter(failed.contains), with: sound, until: deadline, for: load)
    }

    /// A client without the language picked in Settings has to wait for those that may have it, but gets its turn
    /// even when they took all the time.
    private func playSABR(
        from sources: [SABRSource], with sound: SABRSurroundSound?, until deadline: ContinuousClock.Instant,
        for load: PlaybackSession
    ) async -> Bool {
        var inOtherLanguages: [(source: SABRSource, info: PlayerInfo)] = []
        for source in sources where !Task.isCancelled {
            guard environment.clock.now() < deadline else {
                load.logStep("❌ out of time for SABR streams", failed: true)
                break
            }
            var result = await ask(source, with: sound, for: load)
            if case .failed = result, source == .tvSignIn, let newest = await newerTVAppVersion(for: load) {
                let known = Self.tvAppVersion
                Self.tvAppVersion = newest
                result = await ask(source, with: sound, for: load)
                if case .failed = result { Self.tvAppVersion = known }
            }
            switch result {
            case .plays: return true
            case .inAnotherLanguage(let info): inOtherLanguages.append((source, info))
            case .failed: break
            }
        }
        for (index, answer) in inOtherLanguages.enumerated() where !Task.isCancelled {
            guard index == 0 || environment.clock.now() < deadline else { break }
            if await playSABR(answer.info, from: answer.source, with: sound, for: load) { return true }
        }
        return false
    }

    private enum SABRResult {
        case plays
        case inAnotherLanguage(PlayerInfo)
        case failed
    }

    private func ask(
        _ source: SABRSource, with sound: SABRSurroundSound?, for load: PlaybackSession
    ) async -> SABRResult {
        do {
            let info = try await sabrInfo(from: source, videoId: load.video.id)
            guard !info.lacksAudio(in: settings.preferredAudioLanguage) else {
                load.logStep("[\(source.rawValue)/SABR] not in the preferred language — asking the others first")
                return .inAnotherLanguage(info)
            }
            return await playSABR(info, from: source, with: sound, for: load) ? .plays : .failed
        } catch {
            load.logStep("[\(source.rawValue)/SABR] player request failed: \(error)")
            return .failed
        }
    }

    private func sabrInfo(from source: SABRSource, videoId: String) async throws -> PlayerInfo {
        switch source {
        case .iOSGoogleApp: try await api.fetchSABRInfo(videoId: videoId, client: .iOSGoogleApp)
        case .visionOS: try await api.fetchSABRInfo(videoId: videoId, client: .visionOS)
        case .iOSProducer: try await api.fetchSABRInfo(videoId: videoId, client: .iOSProducer)
        case .tvSignIn: try await sabrInfoWithTVSignIn(videoId: videoId)
        }
    }

    /// The TV sign-in's answer, with the `n` in its stream's address solved.
    func sabrInfoWithTVSignIn(videoId: String) async throws -> PlayerInfo {
        let player = try await environment.playerScript()
        do {
            let info = try await api.fetchSABRInfo(
                videoId: videoId,
                client: .tvSamsungSABR(version: Self.tvAppVersion, signatureTimestamp: player.signatureTimestamp))
            signInWasRefused = false
            if let stream = info.sabr, let challenge = HLSNChallenge.queryValue(in: stream.url) {
                let solutions = try await NChallengeSolver.shared.solve([challenge], player: player)
                stream.move(to: HLSNChallenge.solvingQueryValue(in: stream.url, with: solutions))
            }
            return info
        } catch {
            if Self.refusesSignIn(error) { signInWasRefused = true }
            throw error
        }
    }

    /// The version of YouTube's TV app served now, when it isn't the one just asked with: YouTube stops answering
    /// old ones some day.
    private func newerTVAppVersion(for load: PlaybackSession) async -> String? {
        guard !signInWasRefused, !Task.isCancelled, let newest = try? await api.fetchTVAppVersion(),
            newest != Self.tvAppVersion
        else { return nil }
        load.logStep("[TVSignIn/SABR] asking as the TV app's current version \(newest)")
        return newest
    }

    /// Plays one client's stream with the surround sound, or in stereo when that doesn't start.
    private func playSABR(
        _ info: PlayerInfo, from source: SABRSource, with sound: SABRSurroundSound?, for load: PlaybackSession
    ) async -> Bool {
        let itsOwn = source == .tvSignIn ? sabrSurroundSound(of: info, for: load) : nil
        defer { itsOwn?.cancel() }
        let sound = load.refusesSurroundSound ? nil : itsOwn ?? sound
        func plan(with sound: SABRSurroundSound?) -> StreamPlan {
            StreamPlan(
                sabr: info, source, codecs: tvCodecPlaybackOrder, conditions: planConditions(for: load),
                surroundSound: sound)
        }
        if await play(plan(with: sound), for: load) { return true }
        guard let sound, sound.isInUse, !Task.isCancelled else { return false }
        load.logStep("[surround] the stream with it didn't start — playing stereo")
        load.refusesSurroundSound = true
        return await play(plan(with: nil), for: load)
    }
}
