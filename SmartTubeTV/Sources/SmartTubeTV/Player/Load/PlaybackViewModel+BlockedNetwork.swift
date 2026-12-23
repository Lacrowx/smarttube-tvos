import AVFoundation
import Foundation
import SmartTubeCore
import os

private let blockedLog = Logger(subsystem: appSubsystem, category: "BlockedNetworkPlayback")

// MARK: - Playback on a blocked network
//
// When YouTube answers "Sign in to confirm you're not a bot", the TV clients with the TV
// sign-in still get adaptive formats with direct URLs (`PlayerClient.tvSamsung`,
// `.tvDowngraded`). Their `n`, and the scrambled signature some videos
// carry, are solved with `NChallengeSolver`.

/// A TV identity the TV sign-in route asks for formats.
enum TVSignInIdentity: String, CaseIterable, Sendable {
    case samsung = "Samsung"
    case downgraded = "Cobalt"

    /// The player script build this identity's timestamp and `n` solutions belong to.
    var playerVariant: YouTubePlayerScript.Variant {
        switch self {
        case .samsung: .main
        case .downgraded: .tcl
        }
    }

    func client(signatureTimestamp: Int) -> PlayerClient {
        switch self {
        case .samsung: .tvSamsung(signatureTimestamp: signatureTimestamp)
        case .downgraded: .tvDowngraded(signatureTimestamp: signatureTimestamp)
        }
    }

    /// Every identity, the one that last got formats first: switching identities means
    /// preparing another player script (a download and a few seconds of parsing).
    /// - Parameter failed: has already been asked for the video, without success.
    static func order(
        preferring preferred: TVSignInIdentity, without failed: TVSignInIdentity? = nil
    ) -> [TVSignInIdentity] {
        ([preferred] + allCases.filter { $0 != preferred }).filter { $0 != failed }
    }
}

/// What the TV sign-in route got for a load's video.
struct TVSignInAnswer {
    /// The Samsung TV client's formats; nil when the request failed.
    let info: PlayerInfo?
}

/// One identity's answer, before its files are solved.
struct UnsolvedTVSignInAnswer: Sendable {
    let info: PlayerInfo
    /// The player script whose signatureTimestamp the request sent, which solves the answer's files.
    let player: YouTubePlayerScript
    /// The request's label in the device log, e.g. "TV sign-in (Samsung)".
    let route: String
}

extension PlaybackViewModel {

    /// The identity that last got formats, for the rest of the app's run.
    static var preferredTVSignInIdentity = TVSignInIdentity.samsung

    /// After a network block: the Samsung TV client with the TV sign-in, with every format's `n`
    /// solved, for the tvOS UHD paths. Nil when signed out, when no request gets formats or when
    /// the files can't be prepared.
    func adaptivePlayerInfoWithTVSignIn(for load: PlaybackSession) async -> PlayerInfo? {
        if let answer = load.tvSignInAdaptive { return answer.info }
        guard hasAuthToken else { return nil }
        // The request for the video's surround sound is this one, when it got an answer.
        var info: PlayerInfo?
        var failed: TVSignInIdentity?
        switch await load.surroundSoundFetch?.value {
        case .surround(let surroundSound): info = surroundSound
        case .stereo(let identity, let solve):
            info = await solve()
            failed = identity
        case .failed(let identity): failed = identity
        case nil: break
        }
        if info == nil, !Task.isCancelled {
            info = await fetchAdaptivePlayerInfoWithTVSignIn(videoId: load.video.id, without: failed)
        }
        // A cancelled request's nil says nothing about the video.
        if !Task.isCancelled { load.tvSignInAdaptive = TVSignInAnswer(info: info) }
        return info
    }

    private func fetchAdaptivePlayerInfoWithTVSignIn(
        videoId: String, without failed: TVSignInIdentity?
    ) async -> PlayerInfo? {
        if let prepare = tvSignInFormatsForTesting { return await prepare(videoId) }
        // The second identity is also a second request: some videos' files are all refused for
        // a while, and fresh URLs are sometimes served where the first ones weren't. So an
        // identity whose player script can't be fetched or prepared gives its turn to Samsung.
        for preferred in TVSignInIdentity.order(preferring: Self.preferredTVSignInIdentity, without: failed) {
            let identity = await usableIdentity(preferred)
            if let answer = await unsolvedAnswer(videoId: videoId, as: identity), let info = await solved(answer) {
                Self.preferredTVSignInIdentity = identity
                return info
            }
            guard !Task.isCancelled else { return nil }
        }
        return nil
    }

    /// The TV sign-in's answer for the video's surround sound. Without surround sound to play its
    /// files aren't solved, so the video doesn't wait for the player script. One identity only:
    /// another would be another request.
    func fetchSurroundSoundWithTVSignIn(videoId: String) async -> SurroundSoundAnswer {
        let hasSurroundSound = { (info: PlayerInfo) in
            !info.isDubbed && info.formats.contains { $0.isPlayableAudio && ($0.audioChannels ?? 2) > 2 }
        }
        if let prepare = tvSignInFormatsForTesting {
            guard let info = await prepare(videoId) else { return .failed(.samsung) }
            return hasSurroundSound(info) ? .surround(info) : .stereo(.samsung, solve: { info })
        }
        let identity = await usableIdentity(Self.preferredTVSignInIdentity)
        guard let answer = await unsolvedAnswer(videoId: videoId, as: identity) else { return .failed(identity) }
        guard hasSurroundSound(answer.info) else {
            return .stereo(identity, solve: { [weak self] in await self?.solved(answer) })
        }
        return await solved(answer).map { .surround($0) } ?? .failed(identity)
    }

    /// `preferred`, or Samsung when `preferred`'s player script can't be fetched or prepared.
    private func usableIdentity(_ preferred: TVSignInIdentity) async -> TVSignInIdentity {
        if preferred != .samsung, await !NChallengeSolver.shared.prepares(preferred.playerVariant) { return .samsung }
        return preferred
    }

    /// `identity`'s answer, asked with the current player script's signatureTimestamp; nil when
    /// the request fails.
    private func unsolvedAnswer(videoId: String, as identity: TVSignInIdentity) async -> UnsolvedTVSignInAnswer? {
        let route = "TV sign-in (\(identity.rawValue))"
        do {
            let player = try await NChallengeSolver.shared.currentPlayer(identity.playerVariant)
            let info = try await api.fetchPlayerInfo(
                videoId: videoId, client: identity.client(signatureTimestamp: player.signatureTimestamp))
            signInWasRefused = false
            return UnsolvedTVSignInAnswer(info: info, player: player, route: route)
        } catch {
            if Self.refusesSignIn(error) { signInWasRefused = true }
            blockedLog.error(
                "\(route, privacy: .public) adaptive failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Solves the scrambled URLs some videos come with and every format's `n`, and waits until the
    /// CDN serves the top file of the codec this device plays. Some videos' top file stays refused
    /// (403) while the lower ones are served: those refused files are dropped, so the video plays
    /// from the best one that is served.
    private func solved(_ answer: UnsolvedTVSignInAnswer) async -> PlayerInfo? {
        let (route, videoId, player) = (answer.route, answer.info.video.id, answer.player)
        do {
            var info = answer.info
            if !info.signatureChallenges.isEmpty {
                let signatures = try await NChallengeSolver.shared.solve(
                    info.signatureChallenges, kind: "sig", player: player)
                info = info.solvingSignatures(signatures)
                blockedLog.notice(
                    "\(route, privacy: .public): solved \(signatures.count) scrambled URLs for \(videoId, privacy: .public)"
                )
            }
            let solutions = try await NChallengeSolver.shared.solve(info.nChallenges, player: player)
            var solved = info.solvingNChallenges(solutions)
            // The CDN refuses fresh URLs for a moment; wait until the top file is served.
            let ladder = Self.checkedLadder(of: solved, decodesAV1: decodesAV1).compactMap(\.url)
            if !ladder.isEmpty {
                let refused = await Self.refusedTop(of: ladder, http: environment.http)
                guard refused.count < ladder.count else {
                    blockedLog.error(
                        "\(route, privacy: .public): every file refused for \(videoId, privacy: .public)")
                    return nil
                }
                if !refused.isEmpty {
                    solved = solved.droppingFormats(at: Set(refused))
                    blockedLog.notice(
                        "\(route, privacy: .public): dropped \(refused.count) refused top file(s) for \(videoId, privacy: .public)"
                    )
                }
            }
            blockedLog.notice(
                "\(route, privacy: .public): adaptive formats ready for \(videoId, privacy: .public)")
            return solved
        } catch {
            blockedLog.error(
                "\(route, privacy: .public) adaptive failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// The files that stand for what the device would play of `info`: AV1 where it decodes it, else VP9.
    static func checkedLadder(of info: PlayerInfo, decodesAV1: Bool) -> [VideoFormat] {
        decodesAV1 ? info.av1VideoLadder(maximumHeight: nil) : info.vp9VideoLadder(hdr: false, maximumHeight: nil)
    }

    /// The URLs at the top of `ladder` (best first) the CDN refuses, up to the first one it
    /// serves: the top gets the usual wait for fresh URLs, the rest one check each.
    private static func refusedTop(of ladder: [URL], http: any MediaHTTP) async -> [URL] {
        var refused: [URL] = []
        for (index, url) in ladder.enumerated() {
            let served =
                index == 0
                ? (200..<300).contains(await CDNReadiness.waitUntilServed(url, http: http))
                : await CDNReadiness.isServed(url, http: http)
            if served { break }
            blockedLog.notice("refused: \(url.host() ?? "?", privacy: .public) rung \(index + 1)/\(ladder.count)")
            refused.append(url)
        }
        return refused
    }

    /// Testing only: `--uitesting-force-vp9-remux` treats the player request and the VP9
    /// path's VisionOS request as bot-checked and skips AV1, so the blocked-network flow and
    /// the WebM path run on any network.
    static var forcesWebMRemux: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--uitesting-force-vp9-remux")
        #else
        false
        #endif
    }

    /// Testing only: `--uitesting-force-bot-check` treats the same requests as bot-checked
    /// but keeps AV1, so the TV sign-in's AV1 path runs on any network. Also true with
    /// `--uitesting-force-vp9-remux`.
    static var forcesBotCheck: Bool {
        #if DEBUG
        forcesWebMRemux || ProcessInfo.processInfo.arguments.contains("--uitesting-force-bot-check")
        #else
        false
        #endif
    }

}
