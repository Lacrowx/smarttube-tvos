import AVFoundation
import AVKit
import Foundation
import Observation
import SmartTubeCore

/// Settings → Playback Check: this Apple TV's limits at once, YouTube's answer when asked.
@MainActor
@Observable
final class PlaybackCheckModel {
    enum NetworkCheck: Equatable {
        case idle
        case running
        case done([PlaybackCheck.Finding])
    }

    private(set) var network = NetworkCheck.idle
    @ObservationIgnored private var networkCheck: Task<Void, Never>?

    /// Leaving the page releases the model and so stops a running check. Not `onDisappear`:
    /// in a Form it can also fire when a row only scrolls out of sight.
    isolated deinit {
        networkCheck?.cancel()
    }

    /// Read each time: the display mode and the Video Codec setting can change.
    func deviceFindings(codecSetting: AppSettings.TVVideoCodec) -> [PlaybackCheck.Finding] {
        PlaybackCheck.Device(
            modelIdentifier: Self.modelIdentifier, displayHeight: PlaybackViewModel.displayMaxVideoHeight(),
            hdrDisplay: AVPlayer.eligibleForHDRPlayback,
            matchesContent: PlayerDisplayMatcher.appWindow()?.avDisplayManager.isDisplayCriteriaMatchingEnabled
                ?? false,
            vp9Decoder: HLSPlaybackPolicy.vp9DecoderAvailable,
            av1Decoder: HLSPlaybackPolicy.av1DecoderAvailable, codecSetting: codecSetting
        ).findings
    }

    func runNetworkCheck(api: InnerTubeAPI, signedIn: Bool) {
        guard network != .running else { return }
        network = .running
        let check = PlaybackCheck.Network(
            streams: { try await api.fetchPlayerInfo(videoId: $0, client: .visionOS) },
            backups: [
                { try await api.fetchPlayerInfo(videoId: $0, client: .iOSGoogleApp) },
                { try await api.fetchPlayerInfo(videoId: $0, client: .iOSProducer) },
            ],
            usesIPv4: { await api.playerRequestsUseIPv4() },
            signedInStreams: signedIn ? Self.signedInStreams(api: api) : nil,
            download: {
                await PlaybackCheck.Network.measureDownload($0, overIPv4: await api.playsOnlyOverIPv4($0))
            })
        // Holds the model only weakly, so leaving the page can release it.
        networkCheck = Task { [weak self] in
            let findings = await check.run()
            self?.network = .done(findings)
        }
    }

    /// Whether a TV identity with the sign-in gets formats, the one that last worked first.
    private static func signedInStreams(api: InnerTubeAPI) -> @Sendable (String) async -> Bool {
        let order = TVSignInIdentity.order(preferring: PlaybackViewModel.preferredTVSignInIdentity)
        return { videoId in
            for identity in order {
                guard let player = try? await NChallengeSolver.shared.currentPlayer(identity.playerVariant),
                    let info = try? await api.fetchPlayerInfo(
                        videoId: videoId, client: identity.client(signatureTimestamp: player.signatureTimestamp))
                else { continue }
                if !info.formats.isEmpty { return true }
            }
            return false
        }
    }

    private static let modelIdentifier: String = {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: system.machine) { String(bytes: $0.prefix { $0 != 0 }, encoding: .utf8) } ?? ""
    }()
}
