import AVFoundation
import Foundation
import SmartTubeCore
import os

private let blockedLog = Logger(subsystem: appSubsystem, category: "BlockedNetworkPlayback")

// MARK: - Playback on a blocked network
//
// When YouTube answers "Sign in to confirm you're not a bot", the TV clients with the TV
// sign-in still get adaptive formats with direct URLs (`fetchPlayerInfoTVSamsungSignedIn`,
// `fetchPlayerInfoTVDowngradedSignedIn`). Their `n`, and the scrambled signature some videos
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

    func fetch(_ api: any InnerTubeAPIProtocol, videoId: String, signatureTimestamp: Int) async throws -> PlayerInfo {
        switch self {
        case .samsung:
            try await api.fetchPlayerInfoTVSamsungSignedIn(videoId: videoId, signatureTimestamp: signatureTimestamp)
        case .downgraded:
            try await api.fetchPlayerInfoTVDowngradedSignedIn(videoId: videoId, signatureTimestamp: signatureTimestamp)
        }
    }

    /// Every identity, the one that last got formats first: switching identities means
    /// preparing another player script (a download and a few seconds of parsing).
    static func order(preferring preferred: TVSignInIdentity) -> [TVSignInIdentity] {
        [preferred] + allCases.filter { $0 != preferred }
    }
}

/// What the TV sign-in route got for a load's video.
struct TVSignInAnswer {
    /// The Samsung TV client's formats; nil when the request failed.
    let info: PlayerInfo?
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
        let info: PlayerInfo?
        if let prepare = tvSignInFormatsForTesting {
            info = await prepare(load.video.id)
        } else {
            info = await fetchAdaptivePlayerInfoWithTVSignIn(videoId: load.video.id)
        }
        // A cancelled request's nil says nothing about the video.
        if !Task.isCancelled { load.tvSignInAdaptive = TVSignInAnswer(info: info) }
        return info
    }

    private func fetchAdaptivePlayerInfoWithTVSignIn(videoId: String) async -> PlayerInfo? {
        let api = self.api
        // The second identity is also a second request: some videos' files are all refused for
        // a while, and fresh URLs are sometimes served where the first ones weren't. So an
        // identity whose player script can't be fetched or prepared gives its turn to Samsung.
        for preferred in TVSignInIdentity.order(preferring: Self.preferredTVSignInIdentity) {
            var identity = preferred
            if identity != .samsung, await !NChallengeSolver.shared.prepares(identity.playerVariant) {
                identity = .samsung
            }
            if let info = await solvedAdaptivePlayerInfo(
                videoId: videoId, route: "TV sign-in (\(identity.rawValue))", variant: identity.playerVariant,
                fetch: { sts in try await identity.fetch(api, videoId: videoId, signatureTimestamp: sts) })
            {
                Self.preferredTVSignInIdentity = identity
                return info
            }
            guard !Task.isCancelled else { return nil }
        }
        return nil
    }

    /// Runs `fetch` with the current player script's signatureTimestamp, solves the scrambled
    /// URLs some videos come with and every format's `n`, and waits until the CDN serves the top
    /// AV1 file. Some videos' top file stays refused (403) while the lower ones are served: those
    /// refused files are dropped, so the video plays from the best one that is served.
    private func solvedAdaptivePlayerInfo(
        videoId: String, route: String, variant: YouTubePlayerScript.Variant,
        fetch: (Int) async throws -> PlayerInfo
    ) async -> PlayerInfo? {
        do {
            let player = try await NChallengeSolver.shared.currentPlayer(variant)
            var info = try await fetch(player.signatureTimestamp)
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
            let ladder = solved.av1VideoLadder(maximumHeight: nil).compactMap(\.url)
            if !ladder.isEmpty {
                let refused = await Self.refusedTop(of: ladder, http: environment.http)
                guard refused.count < ladder.count else {
                    blockedLog.error(
                        "\(route, privacy: .public): every AV1 file refused for \(videoId, privacy: .public)")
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

    /// After a bot check: plays the TV sign-in's VP9 WebM files above 1080p through
    /// `WebMRemuxServer`, HDR (`vp9.2`) when the display can show it. Returns false to fall back.
    func tryWebMRemuxPlayback(for load: PlaybackSession, info: PlayerInfo) async -> Bool {
        let cap = load.quality.effectiveQuality.maxHeight
        let hdrLadder = info.vp9VideoLadder(hdr: true, maximumHeight: cap)
        let wantsHDR =
            AVPlayer.eligibleForHDRPlayback
            && hdrLadder.contains { load.blockedWithoutHLS || $0.nominalHeight > 1080 }
        if wantsHDR, await playWebM(for: load, info: info, ladder: hdrLadder, hdr: true) { return true }
        return await playWebM(
            for: load, info: info, ladder: info.vp9VideoLadder(hdr: false, maximumHeight: cap), hdr: false)
    }

    private func playWebM(for load: PlaybackSession, info: PlayerInfo, ladder: [VideoFormat], hdr: Bool) async -> Bool {
        let route = PlaybackRoute(.webM(hdr: hdr))
        let label = route.description
        // The audio rendition is played from MP4 byte ranges (DASHToHLS reads MP4 indexes only),
        // the original-language track first, as on the other routes.
        let audio = info.bestAdaptiveAudioFormat
        guard load.blockedWithoutHLS || ladder.contains(where: { $0.nominalHeight > 1080 }), !ladder.isEmpty,
            let audio
        else {
            load.logStep("[\(label)] no VP9 above 1080p or no MP4 audio")
            return false
        }
        guard
            let server = await WebMRemuxServer.prepare(
                ladder: ladder, hdr: hdr, audio: audio,
                client: .init(userAgent: InnerTubeClients.MWEB.userAgent, http: environment.http)),
            let playlistURL = await server.start(atSeconds: load.savedPositionToRestore)
        else {
            load.logStep("[\(label)] server could not start", failed: true)
            return false
        }
        // Preparing the server may outlast this video's load.
        guard isCurrentLoad(load) else {
            server.stop()
            return false
        }
        load.playerInfo = info
        load.captions.availableCaptions = info.captionTracks
        autoApplyCaptionPreference(tracks: info.captionTracks, to: load)
        load.lastAttemptedStreamURL = ladder.first?.url
        // The playlist already starts at the resume position (EXT-X-START); no seek afterwards.
        let resumePosition = load.savedPositionToRestore
        load.savedPositionToRestore = nil
        let item = AVPlayerItem(url: playlistURL)
        // The server is kept only once its item is the player's: a swap that aborts must leave
        // the current item with its own server.
        if await playPreparedItem(item, for: load, info: info, route: route) {
            load.webMRemuxServer = server
            load.quality.availableFormats = ladder.filter { format in
                server.variants.contains { $0.format.height == format.height }
            }
            return true
        }
        server.stop()
        if player.currentItem === item {
            load.webMRemuxServer?.stop()
            load.webMRemuxServer = nil
        }
        load.savedPositionToRestore = resumePosition
        load.logStep("[\(label)] failed")
        return false
    }
}
