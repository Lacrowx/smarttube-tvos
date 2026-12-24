import Foundation
import os

private let sabrLog = Logger(subsystem: appSubsystem, category: "SABRAccess")

/// Where and with what a SABR stream is asked for. The stream's copies share it, so a change counts for all its files.
final class SABRAccess: Sendable {
    /// Asks for the video's player answer again.
    typealias Renewal = @Sendable () async throws -> SABRStream?

    private struct State {
        /// The address from the player answer.
        var issued: URL
        /// The address in use, which can be another server's.
        var url: URL
        var configuration: Data
        var answer = 0
        var failedHosts: Set<String> = []
        var ask: Renewal?
        /// The request for the next player answer. One that failed stays, so that it isn't sent again.
        var renewal: Task<Void, Never>?
        var wasRenewedEarly = false

        var host: String? { url.host() }

        /// The next server that has the stream: a redirect's own second one before the two in the player answer.
        var elsewhere: URL? {
            [StreamHosts.mirror(of: url), issued, StreamHosts.mirror(of: issued)].compactMap(\.self).first {
                guard let host = $0.host() else { return false }
                return host != self.host && !failedHosts.contains(host)
            }
        }
    }

    /// How long before it expires a stream is renewed.
    static let renewsBefore: TimeInterval = 5 * 60

    private let state: OSAllocatedUnfairLock<State>

    init(url: URL, configuration: Data) {
        state = OSAllocatedUnfairLock(initialState: State(issued: url, url: url, configuration: configuration))
    }

    var grant: SABRStream.Grant {
        state.withLock { SABRStream.Grant(url: $0.url, configuration: $0.configuration, answer: $0.answer) }
    }

    // MARK: Servers

    func correct(to url: URL) { state.withLock { ($0.issued, $0.url) = (url, url) } }

    func move(to url: URL) { state.withLock { $0.url = url } }

    func follow(_ redirect: URL) -> Bool {
        state.withLock { state in
            guard let host = redirect.host(), !state.failedHosts.contains(host) else { return false }
            state.url = redirect
            return true
        }
    }

    var isRedirected: Bool {
        state.withLock { state in
            ![state.issued, StreamHosts.mirror(of: state.issued)].contains { $0?.host() == state.host }
        }
    }

    var hasOtherServer: Bool { state.withLock { $0.elsewhere != nil } }

    func leave(_ host: String) -> Bool {
        state.withLock { state in
            // Another file's request has already left it.
            guard state.host == host else { return true }
            state.failedHosts.insert(host)
            guard let next = state.elsewhere else { return false }
            state.url = next
            return true
        }
    }

    // MARK: Renewal

    func renews(with ask: @escaping Renewal) { state.withLock { $0.ask = ask } }

    func hasExpired(now: Date) -> Bool { expiry.map { $0 <= now } ?? false }

    private var expiry: Date? { state.withLock { StreamHosts.expiry(of: $0.issued) } }

    func renewIfExpiring(_ stream: SABRStream, now: Date) async {
        guard let expiry, now >= expiry.addingTimeInterval(-Self.renewsBefore) else { return }
        let renewal = state.withLock { startRenewal(of: stream, in: &$0) }
        if now >= expiry { await renewal?.value }
    }

    func renew(_ stream: SABRStream, after used: SABRStream.Grant) async -> Bool {
        let renewal = state.withLock { state -> Task<Void, Never>? in
            guard state.answer == used.answer, state.renewal == nil else { return state.renewal }
            guard !state.wasRenewedEarly else { return nil }
            state.wasRenewedEarly = true
            return startRenewal(of: stream, in: &state)
        }
        await renewal?.value
        return state.withLock { $0.answer != used.answer }
    }

    private func startRenewal(of stream: SABRStream, in state: inout State) -> Task<Void, Never>? {
        guard state.renewal == nil, let ask = state.ask else { return state.renewal }
        let renewal = Task {
            do {
                guard let new = try await ask() else { return }
                adopt(new, for: stream)
            } catch {
                sabrLog.error("not renewed: \(String(describing: error), privacy: .public)")
            }
        }
        state.renewal = renewal
        return renewal
    }

    private func adopt(_ new: SABRStream, for stream: SABRStream) {
        let (url, configuration) = (new.grant.url, new.grant.configuration)
        let isAdopted = state.withLock { state in
            // The files in use have to be the same. Whether IPv4 has to be asked for is known only of a stream that
            // already came over it.
            guard Set(new.formats.map(\.id)).isSuperset(of: stream.formats.map(\.id)),
                !StreamHosts.isIssuedToIPv4(url) || StreamHosts.isIssuedToIPv4(state.issued)
            else { return false }
            (state.issued, state.url, state.configuration) = (url, StreamHosts.shared.reroute(url), configuration)
            state.answer += 1
            state.failedHosts = []
            state.renewal = nil
            return true
        }
        sabrLog.notice("\(isAdopted ? "renewed" : "not renewed: the new answer has other files", privacy: .public)")
    }
}
