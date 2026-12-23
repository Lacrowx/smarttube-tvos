import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - IPv4 for bot-checked player requests
//
// YouTube's bot check can hit a network's IPv6 address while its IPv4 address is still served
// (seen 2026-12-14: every client refused over IPv6, all of them served over IPv4). The stream
// servers then refuse the URLs of most videos over IPv6 too (seen 2026-12-20), so the player
// loads those over IPv4 as well (`playsOnlyOverIPv4`).

extension InnerTubeAPI {

    /// Set while a request should go out over IPv4 (`ConnectRelay`).
    @TaskLocal static var sendsOverIPv4 = false

    /// How long `/player` keeps going over IPv4 first after IPv6 was bot-checked.
    static let ipv4PreferenceInterval: TimeInterval = 30 * 60
    /// How long `/player` isn't retried over IPv4 after IPv4 failed too: every retry is one
    /// more request from a refused network, or a wait for a connection that doesn't come.
    static let ipv4SkipInterval: TimeInterval = 30 * 60
    /// How long after an answer over IPv4 a refusal there is taken as the one client's, not the network's.
    static let ipv4ServedInterval: TimeInterval = 60

    /// Sends `send`'s request: over IPv4 inside `withIPv4Fallback`'s second try.
    func transportData(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard Self.sendsOverIPv4 else { return try await session.data(for: request) }
        if let relayed = await relaySession() { return try await relayed.data(for: request) }
        return try await (ipv4Session ?? session).data(for: request)
    }

    /// Asks the relay each time: it drops its session when its listener dies and starts a new one.
    private func relaySession() async -> RelaySession? {
        await ipv4Relay?.session(configuration: session.configuration)
    }

    private func canSendOverIPv4() async -> Bool {
        if ipv4Session != nil { return true }
        return await relaySession() != nil
    }

    private var retriesOverIPv4: Bool {
        pathHasIPv6 && pathHasIPv4 && !(ipv4SkippedUntil.map { $0 > Date() } ?? false)
    }

    /// Runs a `/player` `request`; when YouTube bot-checks it over IPv6, asks once more over
    /// IPv4, and while IPv4 keeps being served there, asks over IPv4 first. Throws
    /// `ipBlocked` whenever the network is bot-checked and IPv4 doesn't serve the request,
    /// also when IPv4 can't be reached, so callers still take their route for a blocked network.
    func withIPv4Fallback(_ request: () async throws -> PlayerInfo) async throws -> PlayerInfo {
        if let until = ipv4PreferredUntil, until > Date(), await canSendOverIPv4() {
            do {
                let info = try await Self.$sendsOverIPv4.withValue(true) { try await request() }
                ipv4ServedAt = Date()
                return info
            } catch APIError.ipBlocked(let reason) {
                if let ipv4ServedAt, Date().timeIntervalSince(ipv4ServedAt) < Self.ipv4ServedInterval {
                    throw APIError.ipBlocked(reason)
                }
                tubeLog.error("/player bot-checked over IPv4 as well — asking over IPv6 first again")
                ipv4PreferredUntil = nil
                skipIPv4()
                throw APIError.ipBlocked(reason)
            } catch let error as APIError {
                // Served over IPv4: the error is about the video or the client, not the network.
                ipv4ServedAt = Date()
                throw error
            } catch let error where !Task.isCancelled {
                // The relay may have lost its listener while the app was suspended: a new one
                // is started for the retry below.
                tubeLog.error(
                    "/player over IPv4 failed (\(error.localizedDescription, privacy: .public)) — asking over IPv6")
                ipv4PreferredUntil = nil
                ipv4Relay?.reset()
            }
        }
        do {
            return try await request()
        } catch APIError.ipBlocked(let reason) where retriesOverIPv4 && !Task.isCancelled {
            guard await canSendOverIPv4() else { throw APIError.ipBlocked(reason) }
            tubeLog.notice("/player bot-checked over IPv6 — asking again over IPv4")
            do {
                let info = try await Self.$sendsOverIPv4.withValue(true) { try await request() }
                preferIPv4()
                return info
            } catch APIError.ipBlocked(let reason) {
                tubeLog.error("/player bot-checked over IPv4 as well")
                skipIPv4()
                throw APIError.ipBlocked(reason)
            } catch let error as APIError {
                // Served over IPv4: the error is about the video or the client, not the network.
                preferIPv4()
                throw error
            } catch let error where !Task.isCancelled {
                tubeLog.error("/player over IPv4 failed: \(error.localizedDescription, privacy: .public)")
                ipv4Relay?.reset()
                skipIPv4()
                throw APIError.ipBlocked(reason)
            }
        }
    }

    private func preferIPv4() {
        tubeLog.notice("/player served over IPv4 — asking there first for \(Int(Self.ipv4PreferenceInterval / 60)) min")
        ipv4PreferredUntil = Date().addingTimeInterval(Self.ipv4PreferenceInterval)
        ipv4ServedAt = Date()
    }

    private func skipIPv4() {
        tubeLog.notice("/player not retried over IPv4 for \(Int(Self.ipv4SkipInterval / 60)) min")
        ipv4SkippedUntil = Date().addingTimeInterval(Self.ipv4SkipInterval)
    }
}

extension InnerTubeAPI {
    /// Whether player requests go over IPv4 first right now (Settings → Playback Check).
    public func playerRequestsUseIPv4() -> Bool {
        ipv4PreferredUntil.map { $0 > Date() } ?? false
    }

    /// Whether `stream` was issued to this network's IPv4 address while the system would load it
    /// over IPv6.
    public func playsOnlyOverIPv4(_ stream: URL) -> Bool {
        pathHasIPv6 && pathHasIPv4 && StreamHosts.isIssuedToIPv4(stream)
    }
}
