import AuthenticationServices

/// Opens a page on a nearby iPhone or iPad, which shows a notification for it. Only Apple's sign-in
/// prompt does that. The Apple TV shows the prompt until the page is closed or leads to `smarttube://`:
/// tvOS has no `cancel()`.
@MainActor
final class DevicePrompt {
    /// False where the system has no such prompt, as in the Simulator.
    static let isAvailable = URL(string: "http://localhost").map { makeSession($0) {}.canStart } ?? false

    private var session: ASWebAuthenticationSession?

    /// Holds on to itself until the prompt ends: the view that opened it can be gone by then, and a
    /// session let go early leaves the prompt on the screen.
    func open(_ page: URL) {
        session = Self.makeSession(page) { self.session = nil }
        if session?.start() != true { session = nil }
    }

    private static func makeSession(_ page: URL, ended: @escaping @MainActor () -> Void) -> ASWebAuthenticationSession {
        ASWebAuthenticationSession(url: page, callback: .customScheme("smarttube")) { _, _ in
            Task { @MainActor in ended() }
        }
    }
}
