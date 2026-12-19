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
    private(set) var channel: UpdateChannel
    /// The version the app was updated to, on its first opening since.
    var updatedVersion: String?

    let installedVersion: String
    /// What the address field starts with: the network part of this Apple TV's own address.
    var addressPrefix: String { tvAddress().flatMap(ATVLoadlyClient.subnetPrefix) ?? "" }

    /// Found by the daily check and not shown yet.
    @ObservationIgnored private var pending: AppUpdate?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let tvAddress: @MainActor () -> String?
    @ObservationIgnored private let fetch:
        @MainActor (_ installedVersion: String, UpdateChannel) async throws -> AppUpdate?
    @ObservationIgnored private let find: @MainActor ([URL]) async -> (any UpdateServer)?
    @ObservationIgnored private let sleep: @MainActor (Duration) async -> Void
    @ObservationIgnored private let quit: @MainActor () -> Void

    private enum Key {
        static let lastCheck = "appUpdate.lastCheck"
        static let skippedVersion = "appUpdate.skippedVersion"
        static let serverAddress = "appUpdate.atvloadlyAddress"
        static let channel = "appUpdate.channel"
        static let channelUnsynced = "appUpdate.channelUnsynced"
        /// The version atvloadly was last told to install, until it is known how that ended.
        static let installing = "appUpdate.installing"
        static let lastOpenedVersion = "appUpdate.lastOpenedVersion"
    }

    init(
        installedVersion: String,
        defaults: UserDefaults = .standard,
        now: @escaping @MainActor () -> Date = { Date() },
        tvAddress: @escaping @MainActor () -> String? = { LocalNetworkAddress.current() },
        fetch: @escaping @MainActor (String, UpdateChannel) async throws -> AppUpdate? = {
            try await AppUpdate.fetch(installedVersion: $0, channel: $1)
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
        channel = defaults.string(forKey: Key.channel).flatMap(UpdateChannel.init) ?? .stable
    }

    // MARK: - After an update

    func announceUpdate() {
        let last = defaults.string(forKey: Key.lastOpenedVersion)
        defaults.set(installedVersion, forKey: Key.lastOpenedVersion)
        let isUpdated =
            if let last = last.flatMap(ReleaseVersion.init), let installed = ReleaseVersion(installedVersion) {
                installed > last
            } else {
                // Versions up to 6.1-beta.2 checked for updates without noting their version.
                last == nil && defaults.object(forKey: Key.lastCheck) != nil
            }
        if isUpdated { updatedVersion = installedVersion }
    }

    // MARK: - Checking

    /// The daily check, also due when the app was opened again without the update it closed for.
    /// `showPending` shows what it found.
    func checkIfDue() async {
        guard step != .installing else { return }
        let unfinished = unfinishedInstall
        if unfinished == nil, let last = defaults.object(forKey: Key.lastCheck) as? Date,
            now().timeIntervalSince(last) < 24 * 60 * 60
        {
            return
        }
        await syncChannel()
        let update = await check()
        pending = update?.version == defaults.string(forKey: Key.skippedVersion) ? nil : update
        if lastCheck != .failed, update?.version != unfinished { defaults.removeObject(forKey: Key.installing) }
    }

    func showPending() async {
        guard let update = pending else { return }
        pending = nil
        present(update)
        if update.version == unfinishedInstall { await resumeInstall(of: update) }
    }

    private var unfinishedInstall: String? {
        let version = defaults.string(forKey: Key.installing)
        return version == installedVersion ? nil : version
    }

    /// Settings → Check for Updates.
    func checkNow() async {
        if let update = await check() { present(update) }
    }

    func skip(_ update: AppUpdate) {
        defaults.set(update.version, forKey: Key.skippedVersion)
        presented = nil
    }

    /// Settings → Update Channel. The next daily check is due at once, and a known atvloadly
    /// follows the channel too, for the updates it installs by itself.
    func choose(_ channel: UpdateChannel) async {
        guard channel != self.channel else { return }
        self.channel = channel
        // Found on the other channel: Install would take this channel's newest, maybe an older one.
        pending = nil
        defaults.set(channel.rawValue, forKey: Key.channel)
        defaults.removeObject(forKey: Key.lastCheck)
        defaults.set(true, forKey: Key.channelUnsynced)
        if lastCheck != .checking { lastCheck = .idle }
        await syncChannel()
    }

    /// Tells a known atvloadly the channel, if it hasn't heard yet. Tried again by the next
    /// daily check when it can't be reached.
    private func syncChannel() async {
        guard defaults.bool(forKey: Key.channelUnsynced), let saved = savedServerAddress,
            let server = await find([saved])
        else { return }
        do {
            let app = try await server.installedApp(bundleID: bundleID, tvAddress: tvAddress())
            let channel = channel
            try await server.follow(channel, app: app)
            // Another one chosen meanwhile is still to be told.
            if channel == self.channel { defaults.removeObject(forKey: Key.channelUnsynced) }
        } catch {
            updateLog.error("atvloadly didn't take the update channel: \(error)")
        }
    }

    private func check() async -> AppUpdate? {
        guard lastCheck != .checking else { return nil }
        lastCheck = .checking
        let channel = channel
        do {
            let update = try await fetch(installedVersion, channel)
            // The answer for a channel left meanwhile says nothing about this one.
            guard channel == self.channel else {
                lastCheck = .idle
                return nil
            }
            defaults.set(now(), forKey: Key.lastCheck)
            lastCheck = update == nil ? .upToDate : .idle
            return update
        } catch {
            updateLog.error("update check failed: \(error.localizedDescription)")
            lastCheck = channel == self.channel ? .failed : .idle
            return nil
        }
    }

    private func present(_ update: AppUpdate) {
        if step != .searching, step != .installing { step = .offer }
        presented = update
    }

    // MARK: - Installing

    /// Installs `update` with atvloadly: at `typedAddress`, else where it last was, else
    /// wherever it is on the network.
    func install(_ update: AppUpdate, typedAddress: String? = nil) async {
        guard step != .searching, step != .installing else { return }
        step = .searching
        guard let server = await findServer(typedAddress: typedAddress) else {
            step = .setUp(typedAddress.map { .noAnswer(at: $0) } ?? .notFound)
            return
        }
        do {
            let app = try await server.installedApp(bundleID: bundleID, tvAddress: tvAddress())
            // Remembered only once it knows this app: any host can answer on the port.
            defaults.set(server.baseURL.absoluteString, forKey: Key.serverAddress)
            try await server.startUpdate(of: app, to: update, channel: channel)
            defaults.removeObject(forKey: Key.channelUnsynced)
            defaults.removeObject(forKey: Key.skippedVersion)
            defaults.set(update.version, forKey: Key.installing)
            step = .installing
            await waitForInstall(of: update, app: app, by: server)
        } catch ATVLoadlyClient.Failure.notInstalledByIt {
            step = .setUp(.notInstalledByIt(server.baseURL))
        } catch {
            updateLog.error("update failed: \(error)")
            step = .failed(Self.message(for: error))
        }
    }

    /// The app was opened before the update was installed: closes it again if atvloadly is still
    /// at it, else shows why it failed.
    private func resumeInstall(of update: AppUpdate) async {
        step = .searching
        guard let saved = savedServerAddress, let server = await find([saved]),
            let app = try? await server.installedApp(bundleID: bundleID, tvAddress: tvAddress())
        else {
            defaults.removeObject(forKey: Key.installing)
            step = .offer
            return
        }
        step = .installing
        await waitForInstall(of: update, app: app, by: server)
    }

    private func findServer(typedAddress: String?) async -> (any UpdateServer)? {
        if let typedAddress {
            guard let address = ATVLoadlyClient.address(from: typedAddress) else { return nil }
            return await find([address])
        }
        if let saved = savedServerAddress, let server = await find([saved]) {
            return server
        }
        return await find(tvAddress().map(ATVLoadlyClient.candidates(near:)) ?? [])
    }

    private var savedServerAddress: URL? { defaults.string(forKey: Key.serverAddress).flatMap(URL.init(string:)) }

    private var bundleID: String { Bundle.main.bundleIdentifier ?? "" }

    /// The Apple TV installs the update only once the app is closed, so the app closes itself,
    /// unless the user left the update screen. The few seconds before that are for reading so, and
    /// for showing an install that fails right away: atvloadly needs no open app for the download.
    /// Waits about as long as atvloadly does: an hour.
    private func waitForInstall(of update: AppUpdate, app: ATVLoadlyClient.App, by server: any UpdateServer) async {
        let secondsToRead = 5
        for poll in 1...720 {
            await sleep(.seconds(poll <= secondsToRead ? 1 : 5))
            // An unanswered question is no answer: keep waiting. atvloadly can stop answering
            // while it installs, so the app closes then too.
            guard let installing = try? await server.isInstalling(app), !installing else {
                if poll >= secondsToRead, presented != nil { return quit() }
                continue
            }
            break
        }
        let outcome = try? await server.installedApp(bundleID: bundleID, tvAddress: tvAddress())
        let reason = outcome?.failure(of: update)
        // Without a known failure, the Apple TV may be about to replace the app.
        if reason == nil { await sleep(.seconds(15)) }
        defaults.removeObject(forKey: Key.installing)
        step = .failed(
            reason.map { "atvloadly: \($0)" }
                ?? String(localized: "atvloadly didn't install the update. Its log shows why."))
    }

    private static func message(for error: Error) -> String {
        switch error as? ATVLoadlyClient.Failure {
        case .severalTVs:
            String(
                localized:
                    "atvloadly installed SmartTube on several Apple TVs and can't tell which one this is. Start the update in atvloadly."
            )
        case .followsOtherSource(let source):
            String(localized: "atvloadly gets SmartTube from \(source). Start the update in atvloadly.")
        case .outdated:
            String(localized: "This atvloadly is too old to install updates. Update atvloadly, then try again.")
        case .refused(let reason):
            String(localized: "atvloadly couldn't start the update: \(reason)")
        case .notInstalledByIt, nil:
            String(localized: "atvloadly stopped answering.")
        }
    }
}

extension Bundle {
    /// The release this app was built as. The release workflow writes a beta's version
    /// ("6.1-beta.2") into Info.plist, because the app's own version can only be numbers.
    var releaseVersion: String {
        object(forInfoDictionaryKey: "SmartTubeReleaseVersion") as? String
            ?? object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
}
