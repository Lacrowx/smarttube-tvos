import Foundation

// MARK: - TV clients with the TV sign-in
//
// For a network YouTube bot-checks: these still get adaptive formats with direct URLs.

extension InnerTubeAPI {

    /// The Samsung TV client with the TV sign-in (device-code OAuth token). On a network YouTube
    /// bot-checks, this still returns adaptive formats with direct URLs up to 2160p (AV1 and
    /// VP9); their `n` must be solved for the player script whose `signatureTimestamp` is sent
    /// here. Throws `notAuthenticated` without a TV sign-in.
    public func fetchPlayerInfoTVSamsungSignedIn(videoId: String, signatureTimestamp: Int) async throws -> PlayerInfo {
        let body = playerBody(
            .tvSamsung, videoId: videoId, wantsHTML5: true, signatureTimestamp: signatureTimestamp)
        let data = try await send(profile: .tvSamsung, endpoint: "player", body: body)
        // Some videos come back with scrambled URLs; the caller solves them with the player
        // script whose signatureTimestamp is sent here.
        return try await parsed(data) {
            try self.parsePlayerInfo(from: $0, videoId: videoId, acceptsSignatureCipher: true)
        }
    }

    /// The generic Cobalt TV client with the TV sign-in: the second identity for a network
    /// YouTube bot-checks, for when the Samsung one gets no playable answer. Send the `tcl`
    /// player script's `signatureTimestamp` and solve `n` with that script.
    public func fetchPlayerInfoTVDowngradedSignedIn(videoId: String, signatureTimestamp: Int) async throws -> PlayerInfo
    {
        let body = playerBody(
            .tvDowngraded, videoId: videoId, wantsHTML5: true, signatureTimestamp: signatureTimestamp)
        let data = try await send(profile: .tvDowngraded, endpoint: "player", body: body)
        return try await parsed(data) {
            try self.parsePlayerInfo(from: $0, videoId: videoId, acceptsSignatureCipher: true)
        }
    }
}
