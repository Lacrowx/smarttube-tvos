import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - A video's streams

extension InnerTubeAPI {

    public func fetchPlayerInfo(videoId: String, client: PlayerClient) async throws -> PlayerInfo {
        switch client {
        case .visionOS: try await fetchPlayerInfoWithSeededSession(videoId: videoId)
        case .iOSProducer: await withVP9Manifest(try await requestPlayerInfo(videoId: videoId, client: client))
        default: try await requestPlayerInfo(videoId: videoId, client: client)
        }
    }

    /// The answer with its `sabr` stream, whose files have no addresses of their own. Throws `missingStreamURLs`
    /// when there is none, except for a video that is live: no client has one then.
    public func fetchSABRInfo(videoId: String, client: PlayerClient) async throws -> PlayerInfo {
        let info =
            client == .visionOS
            ? try await fetchPlayerInfoWithSeededSession(videoId: videoId, sabrClient: .visionOS)
            : try await requestPlayerInfo(videoId: videoId, client: client, sabrClient: SABRClient(client))
        guard info.sabr != nil || info.isLiveNow else { throw APIError.missingStreamURLs }
        info.sabr?.renews { [weak self] in try await self?.fetchSABRInfo(videoId: videoId, client: client).sabr }
        return info
    }

    /// Asks in the session the app has, read once, so a session change doesn't mix two in a request.
    private func requestPlayerInfo(
        videoId: String, client: PlayerClient, in session: WatchPageSession? = nil, sabrClient: SABRClient? = nil
    ) async throws -> PlayerInfo {
        guard !client.isSignedIn else {
            return try await sendPlayerRequest(
                videoId: videoId, client: client, visitorData: nil, sabrClient: sabrClient)
        }
        let visitorData = client.wantsHTML5 ? (session ?? playerSession)?.visitorData ?? homeVisitorData : nil
        return try await withIPv4Fallback {
            try await sendPlayerRequest(
                videoId: videoId, client: client, visitorData: visitorData, sabrClient: sabrClient)
        }
    }

    private func sendPlayerRequest(
        videoId: String, client: PlayerClient, visitorData: String?, sabrClient: SABRClient? = nil
    ) async throws -> PlayerInfo {
        // androidVR sends the timestamp when it is known, but plays without it.
        let timestamp = client == .androidVR ? await fetchSignatureTimestampIfNeeded() : client.signatureTimestamp
        let body = playerBody(
            client.profile, videoId: videoId, visitorData: visitorData, wantsHTML5: client.wantsHTML5,
            signatureTimestamp: timestamp)
        let data = try await send(profile: client.profile, endpoint: "player", body: body, visitorData: visitorData)
        return try await parsed(data) {
            try self.parsePlayerInfo(
                from: $0, videoId: videoId, acceptsSignatureCipher: client.isSignedIn, sabrClient: sabrClient)
        }
    }

    /// The version of YouTube's TV app that youtube.com serves now.
    public func fetchTVAppVersion() async throws -> String {
        guard let url = URL(string: "https://www.youtube.com/tv") else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.setValue(InnerTubeClients.TVSamsung.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await session.data(for: request)
        let page = String(bytes: data, encoding: .utf8) ?? ""
        guard let version = page.firstMatch(of: /"INNERTUBE_CLIENT_VERSION"\s*:\s*"([\d.]+)"/)?.1 else {
            throw URLError(.cannotParseResponse)
        }
        return String(version)
    }

    // MARK: - visionOS's session

    /// Loads visionOS's session unless there is a fresh one, so that the first video that needs visionOS doesn't
    /// wait for it.
    public func preparePlayerSession() async {
        guard playerSession?.isFresh != true else { return }
        // Any public video's page will do: YouTube's first.
        await loadPlayerSession(videoId: "jNQXAC9IVRw")
    }

    private func loadPlayerSession(videoId: String) async {
        let change = networkChanges
        let load =
            playerSessionLoad
            ?? Task {
                keep(await seededWatchPageSession(videoId: videoId), loadedAt: change)
                // After a network change it is another load's.
                if change == networkChanges { playerSessionLoad = nil }
            }
        playerSessionLoad = load
        await load.value
    }

    /// visionOS needs the session of a watch page, a full HTML download, so a seeded one is reused
    /// until it gets old, the network changes or YouTube rejects it.
    private func fetchPlayerInfoWithSeededSession(
        videoId: String, sabrClient: SABRClient? = nil
    ) async throws -> PlayerInfo {
        guard let session = playerSession, session.isFresh else {
            await loadPlayerSession(videoId: videoId)
            return try await requestPlayerInfo(videoId: videoId, client: .visionOS, sabrClient: sabrClient)
        }
        do {
            return try await requestPlayerInfo(
                videoId: videoId, client: .visionOS, in: session, sabrClient: sabrClient)
        } catch let error where !Task.isCancelled {
            // A refused network refuses the new session too: asking again only adds requests.
            if case APIError.ipBlocked = error {
                if playerSession?.visitorData == session.visitorData { playerSession?.wasBlocked = true }
                throw error
            }
            tubeLog.notice("player session failed (\(error.localizedDescription)) — trying a new one")
            let change = networkChanges
            guard let newSession = await seededWatchPageSession(videoId: videoId) else { throw error }
            let info = try await requestPlayerInfo(
                videoId: videoId, client: .visionOS, in: newSession, sabrClient: sabrClient)
            // Kept only now that it did better: an unavailable video fails in any session, and the
            // old one still works for the others.
            keep(newSession, loadedAt: change)
            return info
        }
    }

    /// A page that didn't load, or loaded before the network changed, replaces nothing.
    private func keep(_ session: WatchPageSession?, loadedAt change: Int) {
        if let session, change == networkChanges { playerSession = session }
    }

    // MARK: - iOSProducer's manifest

    /// `info` with its HLS manifest asking for visionOS's codec set. Keeps the manifest as served
    /// (H.264 only) when the CDN refuses the rewritten one, as it will once YouTube signs `dover`.
    private func withVP9Manifest(_ info: PlayerInfo) async -> PlayerInfo {
        guard let hlsURL = info.hlsURL, let vp9URL = InnerTubeClients.IOSProducer.vp9ManifestURL(hlsURL) else {
            return info
        }
        guard await servesManifest(vp9URL, userAgent: InnerTubeClients.IOSProducer.userAgent) else {
            tubeLog.notice("iOSProducer: VP9 manifest refused — keeping the H.264 one")
            return info
        }
        var withVP9 = info
        withVP9.hlsURL = vp9URL
        return withVP9
    }

    private func servesManifest(_ url: URL, userAgent: String) async -> Bool {
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await session.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}
