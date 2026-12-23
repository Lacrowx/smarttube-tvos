import Foundation

// MARK: - YouTube on this network

extension PlaybackCheck {

    /// One run of the YouTube checks: a few player requests and one short download, so it
    /// runs only when asked (every request from a refused network can extend the refusal).
    public struct Network: Sendable {

        public enum Download: Sendable, Equatable {
            case bitsPerSecond(Double)
            case refused(status: Int)
            case failed
        }

        /// The main 4K streams (VisionOS).
        let streams: @Sendable (String) async throws -> PlayerInfo
        /// The other signed-out sources, asked only when the main streams fail without a refusal.
        let backups: [@Sendable (String) async throws -> PlayerInfo]
        /// Whether player requests now go over IPv4 because IPv6 was refused.
        let usesIPv4: @Sendable () async -> Bool
        /// The TV sign-in's streams for a video; nil when signed out.
        let signedInStreams: (@Sendable (String) async -> Bool)?
        let download: @Sendable (URL) async -> Download

        public init(
            streams: @escaping @Sendable (String) async throws -> PlayerInfo,
            backups: [@Sendable (String) async throws -> PlayerInfo],
            usesIPv4: @escaping @Sendable () async -> Bool,
            signedInStreams: (@Sendable (String) async -> Bool)?,
            download: @escaping @Sendable (URL) async -> Download = { await Network.measureDownload($0) }
        ) {
            self.streams = streams
            self.backups = backups
            self.usesIPv4 = usesIPv4
            self.signedInStreams = signedInStreams
            self.download = download
        }

        /// A 4K HDR nature film; less watched than a viral video, which YouTube may still serve
        /// when it refuses others.
        public static let testVideoId = "QZl_HuHjfnQ"
        /// YouTube recommends 20 Mbit/s for 4K; HDR peaks run higher.
        static let fourKBitsPerSecond: Double = 25_000_000

        /// Runs the checks with the first of `videoIds` YouTube has (a video can be removed).
        public func run(videoIds: [String] = [testVideoId]) async -> [Finding] {
            var info: PlayerInfo?
            var failure: (any Error)?
            var videoId = videoIds.first ?? Self.testVideoId
            for id in videoIds {
                videoId = id
                do {
                    info = try await streams(id)
                    failure = nil
                    break
                } catch {
                    failure = error
                    guard Self.isAboutTheVideo(error) else { break }
                }
            }
            if let error = failure as? URLError, Self.offline.contains(error.code) {
                return [
                    Finding(
                        "Streams", String(localized: "No connection"), .problem,
                        detail: String(localized: "The Apple TV can't reach YouTube.")),
                    Finding("Backup Streams", String(localized: "Not checked"), .notChecked),
                    Finding("Sign-In Streams", String(localized: "Not checked"), .notChecked),
                    Finding("Video Servers", String(localized: "Not checked"), .notChecked),
                ]
            }
            let streamsFinding = await streamsFinding(info: info, failure: failure)
            let mainWorks = streamsFinding.status != .problem
            let backupsFinding: Finding
            if mainWorks {
                backupsFinding = Finding("Backup Streams", String(localized: "Not needed"), .notChecked)
            } else if case .ipBlocked? = failure as? APIError {
                // The backups would be refused too, and each request can extend the refusal.
                backupsFinding = Finding("Backup Streams", String(localized: "Not checked"), .notChecked)
            } else {
                backupsFinding = await self.backupsFinding(videoId: videoId)
            }
            return [
                streamsFinding,
                backupsFinding,
                await signedInFinding(videoId: videoId, mainWorks: mainWorks),
                await serversFinding(info: info),
            ]
        }

        private func streamsFinding(info: PlayerInfo?, failure: (any Error)?) async -> Finding {
            if let info {
                let height = info.formats.compactMap { $0.url == nil ? nil : $0.nominalHeight }.max()
                let value =
                    height.map { String(localized: "Working, up to \(String($0))p") } ?? String(localized: "Working")
                guard await usesIPv4() else { return Finding("Streams", value, .ok) }
                return Finding(
                    "Streams", value, .notice,
                    detail: String(localized: "YouTube refuses this network's IPv6 address, so the app asks over IPv4.")
                )
            }
            switch failure as? APIError {
            case .ipBlocked?:
                return Finding(
                    "Streams", String(localized: "Refused"), .problem,
                    detail: String(localized: "YouTube is limiting this network."))
            case let error? where error.isMissingStreamURLs:
                return Finding(
                    "Streams", String(localized: "No playable streams"), .problem,
                    detail: String(
                        localized: "YouTube changed how it sends videos. A newer version of the app is probably needed."
                    ))
            default:
                return Finding(
                    "Streams", String(localized: "Not working"), .problem, detail: failure?.localizedDescription)
            }
        }

        private func backupsFinding(videoId: String) async -> Finding {
            var working = 0
            for backup in backups where (try? await backup(videoId)) != nil { working += 1 }
            let value = String(localized: "\(working) of \(backups.count) working")
            return working > 0 ? Finding("Backup Streams", value, .ok) : Finding("Backup Streams", value, .problem)
        }

        private func signedInFinding(videoId: String, mainWorks: Bool) async -> Finding {
            guard let signedInStreams else {
                return Finding(
                    "Sign-In Streams", String(localized: "Signed out"), mainWorks ? .notChecked : .notice,
                    detail:
                        String(
                            localized:
                                "Signing in with Google in Settings → Account keeps videos playing when YouTube limits this network."
                        )
                )
            }
            guard await signedInStreams(videoId) else {
                return Finding(
                    "Sign-In Streams", String(localized: "Not working"), .problem,
                    detail: String(localized: "Sign out and sign in again in Settings → Account."))
            }
            return Finding("Sign-In Streams", String(localized: "Working"), .ok)
        }

        private func serversFinding(info: PlayerInfo?) async -> Finding {
            let best = info?.formats.filter { $0.url != nil && $0.height > 0 }.max {
                $0.nominalHeight < $1.nominalHeight
            }
            guard let url = best?.url else {
                return Finding("Video Servers", String(localized: "Not checked"), .notChecked)
            }
            switch await download(url) {
            case .bitsPerSecond(let speed):
                let value = "\(Int((speed / 1_000_000).rounded())) Mbit/s"
                guard speed >= Self.fourKBitsPerSecond else {
                    return Finding(
                        "Video Servers", value, .notice,
                        detail: String(localized: "4K may stop to load at this speed; lower qualities play smoothly."))
                }
                return Finding("Video Servers", value, .ok, detail: String(localized: "Fast enough for 4K."))
            case .refused(let status):
                return Finding(
                    "Video Servers", String(localized: "Refused (HTTP \(status))"), .problem,
                    detail: String(localized: "YouTube's video servers refuse this network."))
            case .failed:
                return Finding("Video Servers", String(localized: "Not reachable"), .problem)
            }
        }

        /// An error about this video rather than the network: another video may still work.
        static func isAboutTheVideo(_ error: any Error) -> Bool {
            guard let error = error as? APIError else { return false }
            switch error {
            case .signInRequired: return true
            case .unavailable: return !error.isMissingStreamURLs
            default: return false
            }
        }

        static let offline: Set<URLError.Code> = [
            .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .timedOut,
            .networkConnectionLost,
        ]

        /// Downloads up to 4 MB of `url` on a connection of its own and times it. A fresh URL
        /// is refused for about 1.5 s, so a 403 is retried for a few seconds first.
        /// - Parameter overIPv4: for a URL that plays only there (`InnerTubeAPI.playsOnlyOverIPv4`).
        public static func measureDownload(_ url: URL, overIPv4: Bool = false) async -> Download {
            let relay = ConnectRelay(ipv4Only: true)
            defer { relay.reset() }
            let relayed = overIPv4 ? await relay.session(configuration: .ephemeral) : nil
            let session = relayed ?? RelaySession(URLSession(configuration: .ephemeral))
            return await FreshURLRetry.run(deadline: .seconds(6)) { remaining in
                var request = URLRequest(
                    url: url, timeoutInterval: FreshURLRetry.requestTimeout(remaining: remaining, cap: 15))
                request.setValue(InnerTubeClients.VisionOS.userAgent, forHTTPHeaderField: "User-Agent")
                request.setValue("bytes=0-4194303", forHTTPHeaderField: "Range")
                let start = ContinuousClock.now
                do {
                    let (data, response) = try await session.data(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard (200..<300).contains(status) else {
                        return (.refused(status: status), FreshURLRetry.isRetryable(status: status, error: nil))
                    }
                    let seconds = start.duration(to: .now) / .seconds(1)
                    return (seconds > 0 ? .bitsPerSecond(Double(data.count) * 8 / seconds) : .failed, false)
                } catch {
                    return (.failed, FreshURLRetry.isRetryable(status: nil, error: error))
                }
            }
        }
    }
}
