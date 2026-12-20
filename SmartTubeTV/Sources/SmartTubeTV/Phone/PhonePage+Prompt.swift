import AuthenticationServices

/// Opens the page on a nearby iPhone or iPad, which shows a notification for it. Only Apple's
/// sign-in prompt does that, so this is a sign-in session that signs nothing in. The Apple TV shows
/// the prompt until the page's Done button ends it: tvOS has no `cancel()`.
extension PhonePage {
    /// False where the system has no such prompt, as in the Simulator.
    static let canPromptDevices = URL(string: "http://localhost").map { makePrompt($0) {}.canStart } ?? false

    func promptDevices() {
        guard let page = url.flatMap({ URL(string: $0.replacing("/#", with: "/?prompt#")) }) else { return }
        prompt = Self.makePrompt(page) { [weak self] in self?.prompt = nil }
        prompt?.start()
    }

    private static func makePrompt(_ url: URL, ended: @escaping @MainActor () -> Void) -> ASWebAuthenticationSession {
        ASWebAuthenticationSession(url: url, callback: .customScheme("smarttube")) { _, _ in
            Task { @MainActor in ended() }
        }
    }
}
