import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - IPv4 for bot-checked player requests
//
// YouTube's bot check can hit a network's IPv6 address while its IPv4 address is still served
// (seen 2026-12-14: every client refused over IPv6, all of them served over IPv4). The stream
// URLs an IPv4 request gets also play over IPv6, so only the `/player` request needs IPv4.

extension InnerTubeAPI {

    /// Set while a request should go out over IPv4 (`IPv4Relay`).
    @TaskLocal static var sendsOverIPv4 = false

    /// How long `/player` keeps going over IPv4 first after IPv6 was bot-checked.
    static let ipv4PreferenceInterval: TimeInterval = 30 * 60

    /// The session `send` uses: the IPv4 one inside `withIPv4Fallback`'s second try.
    func transportSession() async -> URLSession {
        guard Self.sendsOverIPv4, let ipv4 = await ipv4SessionIfAvailable() else { return session }
        return ipv4
    }

    private func ipv4SessionIfAvailable() async -> URLSession? {
        if let ipv4Session { return ipv4Session }
        ipv4Session = await ipv4Relay?.session(configuration: session.configuration)
        return ipv4Session
    }

    /// Runs a `/player` `request`; when YouTube bot-checks it over IPv6, asks once more over
    /// IPv4, and while IPv4 keeps being served there, asks over IPv4 first. Throws
    /// `ipBlocked` only when IPv4 is bot-checked too (or the network has no IPv6).
    func withIPv4Fallback(_ request: () async throws -> PlayerInfo) async throws -> PlayerInfo {
        if let until = ipv4PreferredUntil, until > Date(), await ipv4SessionIfAvailable() != nil {
            do {
                return try await Self.$sendsOverIPv4.withValue(true) { try await request() }
            } catch let error as APIError {
                guard case .ipBlocked = error else { throw error }
                tubeLog.error("/player bot-checked over IPv4 as well — asking over IPv6 first again")
                ipv4PreferredUntil = nil
                throw error
            }
        }
        do {
            return try await request()
        } catch APIError.ipBlocked(let reason) where pathHasIPv6 && !Task.isCancelled {
            guard await ipv4SessionIfAvailable() != nil else { throw APIError.ipBlocked(reason) }
            tubeLog.notice("/player bot-checked over IPv6 — asking again over IPv4")
            do {
                let info = try await Self.$sendsOverIPv4.withValue(true) { try await request() }
                preferIPv4()
                return info
            } catch let error as APIError {
                if case .ipBlocked = error {
                    tubeLog.error("/player bot-checked over IPv4 as well")
                } else {
                    // Served over IPv4: the error is about the video or the client, not the network.
                    preferIPv4()
                }
                throw error
            }
        }
    }

    private func preferIPv4() {
        tubeLog.notice("/player served over IPv4 — asking there first for \(Int(Self.ipv4PreferenceInterval / 60)) min")
        ipv4PreferredUntil = Date().addingTimeInterval(Self.ipv4PreferenceInterval)
    }
}

extension InnerTubeAPI {
    /// Whether player requests go over IPv4 first right now (Settings → Playback Check).
    public func playerRequestsUseIPv4() -> Bool {
        ipv4PreferredUntil.map { $0 > Date() } ?? false
    }
}
