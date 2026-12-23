import Foundation
import SmartTubeCore

// MARK: - SABR streams
//
// YouTube's own way of streaming, which needs no address for a file. Every video starts with it; the streams with
// addresses are the backup. Live streams don't have it.

extension PlaybackViewModel {
    /// The version of YouTube's TV app that last got a stream, for the rest of the app's run.
    static var tvAppVersion = InnerTubeClients.TV.version

    /// Plays the video over SABR, as every load begins, also a reload after a failure.
    /// - Parameter prefetched: the first client's answer; a regular one says that the client has no such stream.
    func playSABRFirst(for load: PlaybackSession, prefetched: PlayerInfo? = nil) async -> Bool {
        guard !load.video.isLive, !Self.forcesWebMRemux else { return false }
        load.sabr = SABRProgress(
            failedMidPlay: load.sabr.failedMidPlay, isServedSignedOut: load.sabr.isServedSignedOut)
        if let prefetched, prefetched.sabr == nil { load.sabr.asked.insert(.iOSGoogleApp) }
        let sources =
            if await preloadCache.isPausedForNetworkBlock { sabrSourcesAfterBlock } else { SABRSource.allCases }
        return await playSABR(
            from: sources.filter { !load.sabr.failedMidPlay.contains($0) }, prefetched: prefetched,
            beforeOthers: true, for: load)
    }

    /// Plays the video over SABR when nothing else does: from the clients that haven't been asked, then in
    /// another language than the one picked in Settings, then from those whose stream failed while it played.
    func playSABRLast(from sources: [SABRSource] = SABRSource.allCases, for load: PlaybackSession) async -> Bool {
        let failed = load.sabr.failedMidPlay
        if await playSABR(from: sources.filter { !failed.contains($0) }, beforeOthers: false, for: load) {
            return true
        }
        return await playSABR(from: sources.filter(failed.contains), beforeOthers: false, for: load)
    }

    /// Who may still get a stream once YouTube refused this network. Every other request can extend the block.
    private var sabrSourcesAfterBlock: [SABRSource] { hasAuthToken ? [.tvSignIn] : [.visionOS] }

    /// - Parameter beforeOthers: other streams can still play, so one that costs quality waits for its turn.
    private func playSABR(
        from sources: [SABRSource], prefetched: PlayerInfo? = nil, beforeOthers: Bool, for load: PlaybackSession
    ) async -> Bool {
        var sources = sources.filter { !load.sabr.asked.contains($0) && ($0 != .tvSignIn || hasAuthToken) }
        guard !load.sabr.isLive, !sources.isEmpty || !load.sabr.inOtherLanguages.isEmpty else { return false }
        // The TV sign-in's stream has the surround sound itself.
        var sound = sources.contains { $0 != .tvSignIn } ? sabrSurroundSound(for: load) : nil
        defer { sound?.cancel() }
        var withoutDubs: [SABRAnswerSetAside] = []
        while !sources.isEmpty, !Task.isCancelled, !load.sabr.isLive {
            let source = sources.removeFirst()
            if beforeOthers, source == .iOSProducer, load.sabr.leavesOutHD || !withoutDubs.isEmpty { continue }
            load.sabr.asked.insert(source)
            switch await ask(
                source, prefetched: source == .iOSGoogleApp ? prefetched : nil, with: sound,
                needsDubs: beforeOthers && !withoutDubs.isEmpty, for: load)
            {
            case .plays: return true
            case .withoutDubs(let info): withoutDubs.append(SABRAnswerSetAside(source: source, info: info))
            case .failed, .waits: break
            case .silent:
                load.logStep("❌ no SABR stream arrives", failed: true)
                sources = []
            case .blocked:
                load.sabr.leavesOutHD = true
                guard beforeOthers, source == .iOSGoogleApp else { break }
                load.refusedSources.insert(.iOSGoogleApp)
                await stopRequestsAfterBlock(of: load)
                sources = sources.filter(sabrSourcesAfterBlock.contains)
                sound?.cancel()
                sound = nil
            }
        }
        let setAside = withoutDubs + (beforeOthers ? [] : load.sabr.inOtherLanguages)
        if !beforeOthers { load.sabr.inOtherLanguages = [] }
        for answer in setAside where !Task.isCancelled {
            switch await playSABR(answer.info, from: answer.source, with: sound, for: load) {
            case .plays: return true
            case .staysSilent: return false
            case .fails: break
            }
        }
        return false
    }

    private enum SABRResult {
        case plays
        /// It only has the original of a video with several languages.
        case withoutDubs(PlayerInfo)
        /// It has its turn after all others (`SABRProgress.inOtherLanguages`).
        case waits
        case failed
        /// Nothing came (`StreamResult.staysSilent`).
        case silent
        case blocked
    }

    private func ask(
        _ source: SABRSource, prefetched: PlayerInfo?, with sound: SABRSurroundSound?, needsDubs: Bool,
        for load: PlaybackSession
    ) async -> SABRResult {
        if let prefetched {
            let result = await play(prefetched, from: source, with: sound, needsDubs: needsDubs, for: load)
            guard case .failed = result, !Task.isCancelled else { return result }
            await preloadCache.invalidatePlayerInfo(for: load.video.id)
        }
        let result = await playNewAnswer(from: source, with: sound, needsDubs: needsDubs, for: load)
        guard case .failed = result, source == .tvSignIn, let newest = await newerTVAppVersion(for: load) else {
            return result
        }
        let known = Self.tvAppVersion
        Self.tvAppVersion = newest
        let newResult = await playNewAnswer(from: source, with: sound, needsDubs: needsDubs, for: load)
        if case .failed = newResult { Self.tvAppVersion = known }
        return newResult
    }

    private func playNewAnswer(
        from source: SABRSource, with sound: SABRSurroundSound?, needsDubs: Bool, for load: PlaybackSession
    ) async -> SABRResult {
        do {
            let info = try await sabrInfo(from: source, for: load)
            if source != .tvSignIn { await preloadCache.resumeAfterNetworkBlock() }
            let result = await play(info, from: source, with: sound, needsDubs: needsDubs, for: load)
            if source == .iOSGoogleApp, case .plays = result {
                await preloadCache.store(playerInfo: info, for: load.video.id)
            }
            return result
        } catch {
            load.logStep("[\(source.rawValue)/SABR] player request failed: \(error)")
            if case APIError.ipBlocked = error { return .blocked }
            return (error as? URLError)?.code == .timedOut ? .silent : .failed
        }
    }

    /// Plays `info` unless another client's answer could be better.
    private func play(
        _ info: PlayerInfo, from source: SABRSource, with sound: SABRSurroundSound?, needsDubs: Bool,
        for load: PlaybackSession
    ) async -> SABRResult {
        load.sabr.note(info, from: source, offersUHD: !tvCodecPlaybackOrder.isEmpty && offersUHD(info, for: load))
        guard info.sabr != nil else {
            load.logStep("[\(source.rawValue)/SABR] live — no client has such a stream")
            return .failed
        }
        guard !info.lacksAudio(in: settings.preferredAudioLanguage) else {
            load.logStep("[\(source.rawValue)/SABR] not in the preferred language — asking the others first")
            load.sabr.inOtherLanguages.append(SABRAnswerSetAside(source: source, info: info))
            return .waits
        }
        guard !info.hidesDubs, info.isDubbed || !needsDubs else {
            load.logStep("[\(source.rawValue)/SABR] only the original language — asking for the dubs first")
            return .withoutDubs(info)
        }
        return switch await playSABR(info, from: source, with: sound, for: load) {
        case .plays: .plays
        case .fails: .failed
        case .staysSilent: .silent
        }
    }

    private func sabrInfo(from source: SABRSource, for load: PlaybackSession) async throws -> PlayerInfo {
        let videoId = load.video.id
        if Self.forcesBotCheck, source != .tvSignIn { throw APIError.ipBlocked("simulated for testing") }
        switch source {
        case .iOSGoogleApp: return try await api.fetchSABRInfo(videoId: videoId, client: .iOSGoogleApp)
        case .visionOS: return try await sabrInfoFromVisionOS(for: load)
        case .iOSProducer: return try await api.fetchSABRInfo(videoId: videoId, client: .iOSProducer)
        case .tvSignIn: return try await sabrInfoWithTVSignIn(videoId: videoId)
        }
    }

    /// VisionOS's answer has its other streams too, so the load needs no second request for them
    /// (`visionOSInfo(for:)`).
    private func sabrInfoFromVisionOS(for load: PlaybackSession) async throws -> PlayerInfo {
        do {
            let info = try await api.fetchSABRInfo(videoId: load.video.id, client: .visionOS)
            load.tvCodecInfoFetch = Task { .success(info.withoutSABR) }
            return info
        } catch {
            if case APIError.ipBlocked = error { load.tvCodecInfoFetch = Task { .failure(error) } }
            throw error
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
    ) async -> StreamResult {
        let itsOwn = source == .tvSignIn ? sabrSurroundSound(of: info, for: load) : nil
        defer { itsOwn?.cancel() }
        let sound = load.refusesSurroundSound ? nil : itsOwn ?? sound
        func plan(with sound: SABRSurroundSound?) -> StreamPlan {
            StreamPlan(
                sabr: info, source, codecs: tvCodecPlaybackOrder, conditions: planConditions(for: load),
                surroundSound: sound)
        }
        let result = await play(plan(with: sound), for: load)
        guard result != .plays, let sound, sound.isInUse, !Task.isCancelled else { return result }
        load.logStep("[surround] the stream with it didn't start — playing stereo")
        let inStereo = await play(plan(with: nil), for: load)
        if inStereo == .plays { load.refusesSurroundSound = true }
        return inStereo
    }
}

/// How far a load's clients were asked for a SABR stream. A reload starts over, but for `failedMidPlay` and
/// `isServedSignedOut`.
struct SABRProgress {
    /// The clients whose stream failed while it played: they come after everything else.
    var failedMidPlay: Set<SABRSource> = []
    var asked: Set<SABRSource> = []
    /// Answers without the language picked in Settings.
    var inOtherLanguages: [SABRAnswerSetAside] = []
    /// The video has a picture above 1080p, or may have one: a client that doesn't has to wait.
    var leavesOutHD = false
    var isLive = false
    /// A client that asks without the sign-in was answered, so the network isn't blocked.
    var isServedSignedOut = false
    /// The first client's other streams, so that the backup needs no second request for them.
    var googleAppAnswer: PlayerInfo?

    fileprivate mutating func note(_ info: PlayerInfo, from source: SABRSource, offersUHD: Bool) {
        if offersUHD { leavesOutHD = true }
        if info.sabr == nil { isLive = true }
        if source != .tvSignIn { isServedSignedOut = true }
        if source == .iOSGoogleApp, info.hlsURL != nil { googleAppAnswer = info.withoutSABR }
    }
}

/// A client's answer that plays only when no better one does.
struct SABRAnswerSetAside {
    let source: SABRSource
    let info: PlayerInfo
}
