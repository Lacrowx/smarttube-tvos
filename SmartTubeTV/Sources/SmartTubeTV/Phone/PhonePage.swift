import AuthenticationServices
import Network
import Observation
import SmartTubeCore

private let phoneLog = AppLogger(category: "PhonePage")

// MARK: - PhonePage

/// The page a phone opens by scanning a QR code, for settings, comments and live chat. The app
/// serves it on the local network while it is on screen. `PhonePage+HTTP.swift` reads the requests,
/// `PhonePageAnswers` answers them.
@MainActor
@Observable
public final class PhonePage {
    /// A fixed port, so a bookmarked page keeps working.
    private static let port: NWEndpoint.Port = 8899
    private static let keyDefaultsKey = "smarttube_phone_page_key"
    private static let connectedDefaultsKey = "smarttube_phone_page_connected"
    private static let keyCharacters = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
    private static let keyLength = 12
    private static let retryDelay: Duration = .seconds(5)

    /// Whether a phone has opened the page with the current key.
    private(set) var hasConnectedPhone: Bool
    /// What the QR code holds. Whoever has it can use the page.
    private(set) var key: String
    private var isListening = false
    private(set) var networkAddress: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var retry: Task<Void, any Error>?
    @ObservationIgnored var openConnections = 0
    @ObservationIgnored private var networkObservation: Task<Void, Never>?
    @ObservationIgnored var answers: PhonePageAnswers?
    @ObservationIgnored var prompt: ASWebAuthenticationSession?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        key = defaults.string(forKey: Self.keyDefaultsKey) ?? ""
        hasConnectedPhone = defaults.bool(forKey: Self.connectedDefaultsKey)
        if key.isEmpty { replaceKey() }
    }

    /// The page's address for the QR code; nil while the app can't serve it. The key is in the
    /// fragment, which browsers don't send.
    var url: String? {
        guard isListening, let networkAddress else { return nil }
        return "http://\(networkAddress):\(Self.port)/#\(key)"
    }

    func phoneConnected() {
        guard !hasConnectedPhone else { return }
        hasConnectedPhone = true
        defaults.set(true, forKey: Self.connectedDefaultsKey)
    }

    /// Every phone has to scan the new code.
    func disconnectPhones() {
        replaceKey()
        hasConnectedPhone = false
        defaults.set(false, forKey: Self.connectedDefaultsKey)
    }

    private func replaceKey() {
        key = String((0..<Self.keyLength).compactMap { _ in Self.keyCharacters.randomElement() })
        defaults.set(key, forKey: Self.keyDefaultsKey)
    }

    // MARK: Listening

    /// A suspended app can't answer, and its listener may be dead when it returns: the app starts
    /// and stops this as it comes and goes.
    public func setRunning(_ isRunning: Bool) {
        guard isRunning != self.isRunning else { return }
        self.isRunning = isRunning
        if isRunning {
            start()
        } else {
            stop()
            answers?.lockSettings()
        }
    }

    private func start() {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // An IPv6 address can be reached from the internet.
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        guard let listener = try? NWListener(using: parameters, on: Self.port) else { return startLater() }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            phoneLog.notice("listener: \(String(describing: state))")
            MainActor.assumeIsolated {
                guard let self, self.listener === listener else { return }
                self.isListening = state == .ready
                if case .failed = state {
                    self.stop()
                    self.startLater()
                }
            }
        }
        // NWListener requires a dispatch queue; the settings and the player are the main actor's.
        listener.start(queue: .main)
        networkObservation = Task { [weak self] in
            for await _ in NWPathMonitor() { self?.networkAddress = LocalNetworkAddress.current() }
        }
    }

    /// The port can still be taken for a moment.
    private func startLater() {
        retry = Task { [weak self] in
            try await Task.sleep(for: Self.retryDelay)
            self?.start()
        }
    }

    private func stop() {
        retry?.cancel()
        networkObservation?.cancel()
        listener?.cancel()
        listener = nil
        isListening = false
    }
}
