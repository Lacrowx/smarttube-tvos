import Foundation
import Observation
import SmartTubeCore
import os

private let tvSignInLog = Logger(subsystem: appSubsystem, category: "TVSignIn")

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

/// One identity's answer, before its files are solved.
private struct UnsolvedAnswer: Sendable {
    let info: PlayerInfo
    /// The player script whose signatureTimestamp the request sent, which solves the answer's files.
    let player: YouTubePlayerScript
    /// The request's label in the device log, e.g. "TV sign-in (Samsung)".
    let route: String
}

/// The requests for a video's streams that carry the TV sign-in, as YouTube's TV app sends them. When YouTube answers
/// the others "Sign in to confirm you're not a bot", they still get streams, and they list surround sound. The `n` of
/// their addresses, and the scrambled signature some videos carry, are solved with `NChallengeSolver`.
@MainActor
@Observable
final class TVSignIn {
    /// The identity that last got formats, for the rest of the app's run.
    static var preferredIdentity = TVSignInIdentity.samsung
    /// The version of YouTube's TV app that last got a stream, for the rest of the app's run.
    static var appVersion = InnerTubeClients.TV.version

    /// YouTube didn't accept the sign-in when it was last used.
    var isRefused = false
    /// Testing only: stands in for the requests for files, which need YouTube's player script.
    @ObservationIgnored var formatsForTesting: ((String) async -> PlayerInfo?)?
    @ObservationIgnored private let api: any InnerTubeAPIProtocol
    @ObservationIgnored private let environment: PlaybackEnvironment

    init(api: any InnerTubeAPIProtocol, environment: PlaybackEnvironment) {
        self.api = api
        self.environment = environment
    }

    // MARK: - Files with addresses

    /// The Samsung TV client's answer with every format's `n` solved, or the second identity's; nil when no request
    /// gets formats or the files can't be prepared.
    /// - Parameter failed: was asked already (`surroundSound(videoId:)`), without success.
    func info(videoId: String, without failed: TVSignInIdentity?) async -> PlayerInfo? {
        if let prepare = formatsForTesting { return await prepare(videoId) }
        // The second identity is also a second request: some videos' files are all refused for
        // a while, and fresh URLs are sometimes served where the first ones weren't. So an
        // identity whose player script can't be fetched or prepared gives its turn to Samsung.
        for preferred in TVSignInIdentity.order(preferring: Self.preferredIdentity, without: failed) {
            let identity = await usableIdentity(preferred)
            if let answer = await unsolvedAnswer(videoId: videoId, as: identity), let info = await solved(answer) {
                Self.preferredIdentity = identity
                return info
            }
            guard !Task.isCancelled else { return nil }
        }
        return nil
    }

    /// The TV sign-in's answer for the video's surround sound. Without surround sound to play its
    /// files aren't solved, so the video doesn't wait for the player script. One identity only:
    /// another would be another request.
    func surroundSound(videoId: String) async -> SurroundSoundAnswer {
        let hasSurroundSound = { (info: PlayerInfo) in
            !info.isDubbed && info.formats.contains { $0.isPlayableAudio && ($0.audioChannels ?? 2) > 2 }
        }
        if let prepare = formatsForTesting {
            guard let info = await prepare(videoId) else { return .failed(.samsung) }
            return hasSurroundSound(info) ? .surround(info) : .stereo(.samsung, solve: { info })
        }
        let identity = await usableIdentity(Self.preferredIdentity)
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
    private func unsolvedAnswer(videoId: String, as identity: TVSignInIdentity) async -> UnsolvedAnswer? {
        let route = "TV sign-in (\(identity.rawValue))"
        do {
            let player = try await NChallengeSolver.shared.currentPlayer(identity.playerVariant)
            let info = try await api.fetchPlayerInfo(
                videoId: videoId, client: identity.client(signatureTimestamp: player.signatureTimestamp))
            isRefused = false
            return UnsolvedAnswer(info: info, player: player, route: route)
        } catch {
            if Self.refuses(error) { isRefused = true }
            tvSignInLog.error(
                "\(route, privacy: .public) adaptive failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Solves the scrambled URLs some videos come with and every format's `n`, and waits until the
    /// CDN serves the top file of the codec this device plays. Some videos' top file stays refused
    /// (403) while the lower ones are served: those refused files are dropped, so the video plays
    /// from the best one that is served.
    private func solved(_ answer: UnsolvedAnswer) async -> PlayerInfo? {
        let (route, videoId, player) = (answer.route, answer.info.video.id, answer.player)
        do {
            var info = answer.info
            if !info.signatureChallenges.isEmpty {
                let signatures = try await NChallengeSolver.shared.solve(
                    info.signatureChallenges, kind: "sig", player: player)
                info = info.solvingSignatures(signatures)
                tvSignInLog.notice(
                    "\(route, privacy: .public): solved \(signatures.count) scrambled URLs for \(videoId, privacy: .public)"
                )
            }
            let solutions = try await NChallengeSolver.shared.solve(info.nChallenges, player: player)
            var solved = info.solvingNChallenges(solutions)
            // The CDN refuses fresh URLs for a moment; wait until the top file is served.
            let ladder = Self.checkedLadder(
                of: solved, decodesAV1: environment.decoders.av1() && !PlaybackViewModel.forcesWebMRemux
            ).compactMap(\.url)
            if !ladder.isEmpty {
                let refused = await Self.refusedTop(of: ladder, http: environment.http)
                guard refused.count < ladder.count else {
                    tvSignInLog.error(
                        "\(route, privacy: .public): every file refused for \(videoId, privacy: .public)")
                    return nil
                }
                if !refused.isEmpty {
                    solved = solved.droppingFormats(at: Set(refused))
                    tvSignInLog.notice(
                        "\(route, privacy: .public): dropped \(refused.count) refused top file(s) for \(videoId, privacy: .public)"
                    )
                }
            }
            tvSignInLog.notice(
                "\(route, privacy: .public): adaptive formats ready for \(videoId, privacy: .public)")
            return solved
        } catch {
            tvSignInLog.error(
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
            tvSignInLog.notice("refused: \(url.host() ?? "?", privacy: .public) rung \(index + 1)/\(ladder.count)")
            refused.append(url)
        }
        return refused
    }

    // MARK: - SABR

    /// The answer with its SABR stream, with the `n` in its stream's address solved.
    func sabrInfo(videoId: String) async throws -> PlayerInfo {
        let player = try await environment.playerScript()
        do {
            let info = try await api.fetchSABRInfo(
                videoId: videoId,
                client: .tvSamsungSABR(version: Self.appVersion, signatureTimestamp: player.signatureTimestamp))
            isRefused = false
            if let stream = info.sabr, let challenge = HLSNChallenge.queryValue(in: stream.url) {
                let solutions = try await NChallengeSolver.shared.solve([challenge], player: player)
                stream.correctAddress(to: HLSNChallenge.solvingQueryValue(in: stream.url, with: solutions))
            }
            info.sabr?.renews { [weak self] in try await self?.sabrInfo(videoId: videoId).sabr }
            return info
        } catch {
            if Self.refuses(error) { isRefused = true }
            throw error
        }
    }

    /// The version of YouTube's TV app served now, when it isn't the one just asked with: YouTube stops answering
    /// old ones some day.
    func newerAppVersion() async -> String? {
        guard !isRefused, !Task.isCancelled, let newest = try? await api.fetchTVAppVersion(),
            newest != Self.appVersion
        else { return nil }
        return newest
    }

    // MARK: - Refused

    /// Whether `error` says that YouTube doesn't accept the sign-in, rather than that the request failed.
    static func refuses(_ error: any Error) -> Bool {
        switch error as? APIError {
        case .ipBlocked, .signInRequired, .notAuthenticated, .httpError(401), .httpError(403): true
        default: false
        }
    }
}
