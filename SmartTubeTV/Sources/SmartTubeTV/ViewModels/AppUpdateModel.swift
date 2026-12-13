import Foundation
import Observation
import SmartTubeCore
import os

private let updateLog = Logger(subsystem: appSubsystem, category: "AppUpdate")

/// Finds new releases and has atvloadly install them.
@MainActor
@Observable
final class AppUpdateModel {
    enum Check { case idle, checking, upToDate, failed }

    enum Step: Equatable {
        case offer
        case searching
        case setUp(SetUpReason)
        case installing
        case failed(String)
    }

    enum SetUpReason: Equatable {
        case notFound
        case noAnswer(at: String)
        case notInstalledByIt(URL)
    }

    /// The update on screen.
    var presented: AppUpdate?
    private(set) var lastCheck = Check.idle
    private(set) var step = Step.offer

    let installedVersion: String
    /// What the address field starts with: the network part of this Apple TV's own address.
    var addressPrefix: String { tvAddress().flatMap(ATVLoadlyClient.subnetPrefix) ?? "" }

    /// Found by the daily check and not shown yet.
    @ObservationIgnored private var pending: AppUpdate?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let tvAddress: @MainActor () -> String?
    @ObservationIgnored private let fetch: @MainActor (_ installedVersion: String) async throws -> AppUpdate?
    @ObservationIgnored private let find: @MainActor ([URL]) async -> (any UpdateServer)?
    @ObservationIgnored private let sleep: @MainActor (Duration) async -> Void
    @ObservationIgnored private let quit: @MainActor () -> Void

    private enum Key {
        static let lastCheck = "appUpdate.lastCheck"
        static let skippedVersion = "appUpdate.skippedVersion"
        static let serverAddress = "appUpdate.atvloadlyAddress"
    }

    init(
        installedVersion: String,
        defaults: UserDefaults = .standard,
        now: @escaping @MainActor () -> Date = { Date() },
        tvAddress: @escaping @MainActor () -> String? = { LocalNetworkAddress.current() },
        fetch: @escaping @MainActor (String) async throws -> AppUpdate? = {
            try await AppUpdate.fetch(installedVersion: $0)
        },
        find: @escaping @MainActor ([URL]) async -> (any UpdateServer)? = { await ATVLoadlyClient.find(among: $0) },
        sleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        quit: @escaping @MainActor () -> Void = { exit(0) }
    ) {
        self.installedVersion = installedVersion
        self.defaults = defaults
        self.now = now
        self.tvAddress = tvAddress
        self.fetch = fetch
        self.find = find
        self.sleep = sleep
        self.quit = quit
    }

    // MARK: - Checking

    /// The daily check. `showPending` shows what it found.
    func checkIfDue() async {
        if let last = defaults.object(forKey: Key.lastCheck) as? Date,
            now().timeIntervalSince(last) < 24 * 60 * 60
        {
            return
        }
        guard let update = await check(), update.version != defaults.string(forKey: Key.skippedVersion) else { return }
        pending = update
    }

    func showPending() {
        guard let update = pending else { return }
        pending = nil
        present(update)
    }

    /// Settings → Check for Updates.
    func checkNow() async {
        if let update = await check() { present(update) }
    }

    func skip(_ update: AppUpdate) {
        defaults.set(update.version, forKey: Key.skippedVersion)
        presented = nil
    }

    private func check() async -> AppUpdate? {
        guard lastCheck != .checking else { return nil }
        lastCheck = .checking
        do {
            let update = try await fetch(installedVersion)
            defaults.set(now(), forKey: Key.lastCheck)
            lastCheck = update == nil ? .upToDate : .idle
            return update
        } catch {
            updateLog.error("update check failed: \(error.localizedDescription)")
            lastCheck = .failed
            return nil
        }
    }

    private func present(_ update: AppUpdate) {
        if step != .searching, step != .installing { step = .offer }
        presented = update
    }

    // MARK: - Installing

    /// Installs the update with atvloadly: at `typedAddress`, else where it last was, else
    /// wherever it is on the network.
    func install(typedAddress: String? = nil) async {
        guard step != .searching, step != .installing else { return }
        step = .searching
        guard let server = await findServer(typedAddress: typedAddress) else {
            step = .setUp(typedAddress.map { .noAnswer(at: $0) } ?? .notFound)
            return
        }
        do {
            let app = try await server.installedApp(
                bundleID: Bundle.main.bundleIdentifier ?? "", tvAddress: tvAddress())
            // Remembered only once it knows this app: any host can answer on the port.
            defaults.set(server.baseURL.absoluteString, forKey: Key.serverAddress)
            try await server.startUpdate(of: app)
            step = .installing
            await waitForInstall(of: app, by: server)
        } catch ATVLoadlyClient.Failure.notInstalledByIt {
            step = .setUp(.notInstalledByIt(server.baseURL))
        } catch {
            updateLog.error("update failed: \(error)")
            step = .failed(Self.message(for: error))
        }
    }

    private func findServer(typedAddress: String?) async -> (any UpdateServer)? {
        if let typedAddress {
            guard let address = ATVLoadlyClient.address(from: typedAddress) else { return nil }
            return await find([address])
        }
        if let saved = defaults.string(forKey: Key.serverAddress).flatMap(URL.init(string:)),
            let server = await find([saved])
        {
            return server
        }
        return await find(tvAddress().map(ATVLoadlyClient.candidates(near:)) ?? [])
    }

    /// The Apple TV installs the update only once the app is closed, so the app closes itself,
    /// unless the user left the update screen. The half minute before that is for showing an
    /// install that fails right away. Waits no longer than atvloadly does: an hour.
    private func waitForInstall(of app: ATVLoadlyClient.App, by server: any UpdateServer) async {
        for poll in 1...720 {
            await sleep(.seconds(5))
            // An unanswered question is no answer: keep waiting. atvloadly can stop answering
            // while it installs, so the app closes then too.
            guard let installing = try? await server.isInstalling(app), !installing else {
                if poll >= 6, presented != nil { return quit() }
                continue
            }
            await sleep(.seconds(15))
            break
        }
        step = .failed("atvloadly didn't install the update. Its log shows why.")
    }

    private static func message(for error: Error) -> String {
        switch error as? ATVLoadlyClient.Failure {
        case .severalTVs:
            "atvloadly installed SmartTube on several Apple TVs and can't tell which one this is. Start the update in atvloadly."
        case .followsOtherSource(let source):
            "atvloadly gets SmartTube from \(source). Start the update in atvloadly."
        case .outdated:
            "This atvloadly is too old to install updates. Update atvloadly, then try again."
        case .refused(let reason):
            "atvloadly couldn't start the update: \(reason)"
        case .notInstalledByIt, nil:
            "atvloadly stopped answering."
        }
    }
}
