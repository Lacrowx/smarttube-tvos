import Foundation
import os

/// Where and with what a SABR stream is asked for. The stream's copies share it, so a change counts for all its files.
final class SABRAccess: Sendable {
    private struct State {
        /// The address from the player answer.
        var issued: URL
        /// The address in use, which can be another server's.
        var url: URL
        var configuration: Data
        var failedHosts: Set<String> = []

        var host: String? { url.host() }

        /// The next server that has the stream: a redirect's own second one before the two in the player answer.
        var elsewhere: URL? {
            [StreamHosts.mirror(of: url), issued, StreamHosts.mirror(of: issued)].compactMap(\.self).first {
                guard let host = $0.host() else { return false }
                return host != self.host && !failedHosts.contains(host)
            }
        }
    }

    private let state: OSAllocatedUnfairLock<State>

    init(url: URL, configuration: Data) {
        state = OSAllocatedUnfairLock(initialState: State(issued: url, url: url, configuration: configuration))
    }

    var grant: SABRStream.Grant {
        state.withLock { SABRStream.Grant(url: $0.url, configuration: $0.configuration) }
    }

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
}
