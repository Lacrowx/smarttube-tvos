import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

/// What atvloadly was asked to do.
private final class ServerCalls: @unchecked Sendable {
    var followed: [UpdateChannel] = []
    var updatedOn: [UpdateChannel] = []
    var builds: [String] = []
    /// Runs while atvloadly takes a channel.
    var whileFollowing: (@MainActor () async -> Void)?
}

private struct FakeServer: UpdateServer {
    let baseURL: URL
    let calls = ServerCalls()
    var failure: ATVLoadlyClient.Failure?
    var installing = false
    /// `isInstalling` gets no answer.
    var unanswered = false
    var failedBuild = ""

    func installedApp(bundleID: String, tvAddress: String?) throws -> ATVLoadlyClient.App {
        if let failure { throw failure }
        let source = #"{"failed_build_id":"\#(failedBuild)","check_error":"update failed: no device"}"#
        let record = #"{"ID":2,"udid":"tv","bundle_identifier":"app","source":\#(source)}"#
        return try JSONDecoder().decode(ATVLoadlyClient.App.self, from: Data(record.utf8))
    }
    func follow(_ channel: UpdateChannel, app: ATVLoadlyClient.App) async {
        calls.followed.append(channel)
        await calls.whileFollowing?()
    }
    func startUpdate(of app: ATVLoadlyClient.App, to update: AppUpdate, channel: UpdateChannel) {
        calls.updatedOn.append(channel)
        calls.builds.append(update.buildID)
    }
    func isInstalling(_ app: ATVLoadlyClient.App) throws -> Bool {
        if unanswered { throw URLError(.timedOut) }
        return installing
    }
}

/// What the model gets from outside, and what it did with it.
@MainActor
private final class World {
    let defaults: UserDefaults
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var release: AppUpdate? = AppUpdate(version: "5.9", buildID: "59", sections: [])
    var offline = false
    var fetches = 0
    var fetchedChannels: [UpdateChannel] = []
    /// Runs while a check waits for its answer.
    var whileFetching: (@MainActor () async -> Void)?
    /// Where atvloadly answers.
    var server: FakeServer?
    var searches: [[String]] = []
    /// How often the app closed itself.
    var quits = 0
    var stepsWhileWaiting: [AppUpdateModel.Step] = []
    var waited = Duration.zero
    var waitedBeforeQuit: Duration?
    private(set) var model: AppUpdateModel!

    init() throws {
        let suite = "AppUpdateModelTests.\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        restart()
    }

    func restart(installedVersion: String = "5.8") {
        model = AppUpdateModel(
            installedVersion: installedVersion, defaults: defaults, now: { self.now }, tvAddress: { "192.168.1.20" },
            fetch: { _, channel in
                self.fetches += 1
                self.fetchedChannels.append(channel)
                await self.whileFetching?()
                if self.offline { throw URLError(.notConnectedToInternet) }
                return self.release
            },
            find: { addresses in
                self.searches.append(addresses.map(\.absoluteString))
                guard let server = self.server, addresses.contains(server.baseURL) else { return nil }
                return server
            },
            sleep: {
                self.waited += $0
                self.stepsWhileWaiting.append(self.model.step)
            },
            quit: {
                self.quits += 1
                self.waitedBeforeQuit = self.waited
            })
    }

    func startServer(failure: ATVLoadlyClient.Failure? = nil, installing: Bool = false) throws {
        server = FakeServer(
            baseURL: try #require(URL(string: "http://192.168.1.5:5533")), failure: failure, installing: installing)
    }

    func checkAndShow() async {
        await model.checkIfDue()
        await model.showPending()
    }

    func install(typedAddress: String? = nil) async {
        guard let release else { return }
        await model.install(release, typedAddress: typedAddress)
    }

    /// The app closed itself for an update and was opened again.
    func closeForUpdateAndReopen(installedVersion: String = "5.8") async throws {
        try startServer(installing: true)
        await checkAndShow()
        await install()
        restart(installedVersion: installedVersion)
    }
}

@MainActor
@Suite("AppUpdateModel")
struct AppUpdateModelTests {

    // MARK: - After an update

    @Test("The first opening after an update says so, once")
    func announcesUpdate() throws {
        let world = try World()
        world.model.announceUpdate()
        #expect(world.model.updatedVersion == nil)

        world.restart(installedVersion: "5.9-beta.1")
        world.model.announceUpdate()
        #expect(world.model.updatedVersion == "5.9-beta.1")

        world.restart(installedVersion: "5.9-beta.1")
        world.model.announceUpdate()
        #expect(world.model.updatedVersion == nil)
    }

    @Test("Going back to an older version is no update")
    func downgrade() throws {
        let world = try World()
        world.model.announceUpdate()
        world.restart(installedVersion: "5.7")
        world.model.announceUpdate()
        #expect(world.model.updatedVersion == nil)
    }

    @Test("An update from a version that didn't note its own is announced too")
    func updateFromBeforeNotices() async throws {
        let world = try World()
        await world.model.checkIfDue()
        world.restart(installedVersion: "5.9")
        world.model.announceUpdate()
        #expect(world.model.updatedVersion == "5.9")
    }

    // MARK: - Checking

    @Test("A new release is shown once a day")
    func daily() async throws {
        let world = try World()
        await world.checkAndShow()
        #expect(world.model.presented?.version == "5.9")

        world.restart()
        world.now += 23 * 60 * 60
        await world.checkAndShow()
        #expect(world.model.presented == nil)
        #expect(world.fetches == 1)

        world.now += 2 * 60 * 60
        await world.checkAndShow()
        #expect(world.model.presented?.version == "5.9")
    }

    @Test("The daily check alone shows nothing")
    func waitsToBeShown() async throws {
        let world = try World()
        await world.model.checkIfDue()
        #expect(world.model.presented == nil)
    }

    @Test("A failed check is repeated the next time")
    func offline() async throws {
        let world = try World()
        world.offline = true
        await world.checkAndShow()
        #expect(world.model.lastCheck == .failed)
        world.offline = false
        await world.checkAndShow()
        #expect(world.model.presented?.version == "5.9")
    }

    @Test("A skipped version comes back only when asked for")
    func skipped() async throws {
        let world = try World()
        await world.checkAndShow()
        world.model.skip(try #require(world.model.presented))
        #expect(world.model.presented == nil)

        world.now += 25 * 60 * 60
        await world.checkAndShow()
        #expect(world.model.presented == nil)

        await world.model.checkNow()
        #expect(world.model.presented?.version == "5.9")
    }

    // MARK: - Channel

    @Test("Stable until Beta is chosen, which is kept and checked at once")
    func chooseBeta() async throws {
        let world = try World()
        #expect(world.model.channel == .stable)
        await world.model.checkIfDue()
        await world.model.choose(.beta)
        world.restart()
        #expect(world.model.channel == .beta)
        await world.model.checkIfDue()
        #expect(world.fetchedChannels == [.stable, .beta])
    }

    @Test("A known atvloadly follows the chosen channel and installs from it")
    func serverFollowsChannel() async throws {
        let world = try World()
        try world.startServer()
        await world.install()
        let calls = try #require(world.server?.calls)
        await world.model.choose(.beta)
        await world.install()
        #expect(calls.followed == [.beta])
        #expect(calls.updatedOn == [.stable, .beta])
    }

    @Test("An update found on the other channel isn't offered after switching")
    func switchDropsPending() async throws {
        let world = try World()
        await world.model.choose(.beta)
        world.release = AppUpdate(version: "5.9-beta.1", buildID: "58", sections: [])
        await world.model.checkIfDue()
        await world.model.choose(.stable)
        world.release = nil
        await world.checkAndShow()
        #expect(world.model.presented == nil)
    }

    @Test("A check that was running when the channel changed counts for neither")
    func switchDuringCheck() async throws {
        let world = try World()
        world.whileFetching = {
            world.whileFetching = nil
            await world.model.choose(.beta)
        }
        await world.model.checkNow()
        #expect(world.model.presented == nil)
        #expect(world.model.lastCheck == .idle)

        await world.checkAndShow()
        #expect(world.fetchedChannels == [.stable, .beta])
        #expect(world.model.presented?.version == "5.9")
    }

    @Test("An atvloadly that couldn't be reached hears of the channel at the next check")
    func channelSyncedLater() async throws {
        let world = try World()
        try world.startServer()
        await world.install()
        let server = world.server
        world.server = nil
        await world.model.choose(.beta)
        world.server = server

        await world.model.checkIfDue()
        #expect(server?.calls.followed == [.beta])
        world.now += 25 * 60 * 60
        await world.model.checkIfDue()
        #expect(server?.calls.followed == [.beta])
    }

    @Test("A channel chosen while atvloadly still took the last one is told later")
    func channelChangedWhileSyncing() async throws {
        let world = try World()
        try world.startServer()
        await world.install()
        let server = try #require(world.server)
        server.calls.whileFollowing = {
            server.calls.whileFollowing = nil
            world.server = nil
            await world.model.choose(.stable)
        }
        await world.model.choose(.beta)
        world.server = server

        await world.model.checkIfDue()
        #expect(server.calls.followed == [.beta, .stable])
    }

    @Test("Without a known atvloadly, choosing a channel searches no network")
    func chooseWithoutServer() async throws {
        let world = try World()
        await world.model.choose(.beta)
        #expect(world.searches.isEmpty)
    }

    @Test("Nothing newer")
    func upToDate() async throws {
        let world = try World()
        world.release = nil
        await world.model.checkNow()
        #expect(world.model.presented == nil)
        #expect(world.model.lastCheck == .upToDate)
    }

    // MARK: - Installing

    @Test("atvloadly is found on the network, and remembered")
    func findsServer() async throws {
        let world = try World()
        try world.startServer()
        await world.install()
        #expect(world.searches.map(\.count) == [254])
        #expect(world.stepsWhileWaiting.allSatisfy { $0 == .installing })
        #expect(!world.stepsWhileWaiting.isEmpty)

        world.restart()
        world.searches = []
        await world.install()
        #expect(world.searches == [["http://192.168.1.5:5533"]])
    }

    @Test("A remembered atvloadly that moved is searched again")
    func serverMoved() async throws {
        let world = try World()
        try world.startServer()
        await world.install()
        world.server = FakeServer(baseURL: try #require(URL(string: "http://192.168.1.6:5533")))
        world.searches = []
        await world.install()
        #expect(world.searches.map(\.count) == [1, 254])
        #expect(world.model.step == .failed("atvloadly didn't install the update. Its log shows why."))
    }

    @Test("Without atvloadly, the set-up page")
    func notFound() async throws {
        let world = try World()
        await world.install()
        #expect(world.model.step == .setUp(.notFound))
        #expect(world.model.addressPrefix == "192.168.1.")
    }

    @Test("A typed address is the only one tried")
    func typedAddress() async throws {
        let world = try World()
        await world.install(typedAddress: "192.168.1.7")
        #expect(world.searches == [["http://192.168.1.7:5533"]])
        #expect(world.model.step == .setUp(.noAnswer(at: "192.168.1.7")))
    }

    @Test("An atvloadly that didn't install SmartTube")
    func notInstalledByIt() async throws {
        let world = try World()
        try world.startServer(failure: .notInstalledByIt)
        await world.install()
        let url = try #require(world.server?.baseURL)
        #expect(world.model.step == .setUp(.notInstalledByIt(url)))
    }

    @Test("Still running after the install means it failed")
    func installFailed() async throws {
        let world = try World()
        try world.startServer()
        await world.install()
        #expect(world.model.step == .failed("atvloadly didn't install the update. Its log shows why."))
        #expect(world.quits == 0)
    }

    @Test("The app closes itself, because the Apple TV doesn't replace an open app")
    func closesItself() async throws {
        let world = try World()
        try world.startServer(installing: true)
        await world.checkAndShow()
        await world.install()
        #expect(world.quits == 1)
        #expect(world.waitedBeforeQuit == .seconds(5))
        #expect(world.server?.calls.builds == ["59"])
    }

    @Test("An install that fails right away is shown with atvloadly's reason")
    func failsRightAway() async throws {
        let world = try World()
        try world.startServer()
        world.server?.failedBuild = "59"
        await world.checkAndShow()
        await world.install()
        #expect(world.model.step == .failed("atvloadly: update failed: no device"))
        #expect(world.waited == .seconds(1))
        #expect(world.quits == 0)
    }

    @Test("Opened before the update is installed, the app closes again")
    func openedTooEarly() async throws {
        let world = try World()
        try await world.closeForUpdateAndReopen()
        await world.checkAndShow()
        #expect(world.model.presented?.version == "5.9")
        #expect(world.model.step == .installing)
        #expect(world.quits == 2)
        #expect(world.server?.calls.builds == ["59"])
    }

    @Test("An update that failed after the app closed says why when it is opened again, once")
    func failedWhileClosed() async throws {
        let world = try World()
        try await world.closeForUpdateAndReopen()
        world.server?.installing = false
        world.server?.failedBuild = "59"
        await world.checkAndShow()
        #expect(world.model.presented?.version == "5.9")
        #expect(world.model.step == .failed("atvloadly: update failed: no device"))

        world.restart()
        await world.checkAndShow()
        #expect(world.model.presented == nil)
    }

    @Test("Opened again without an atvloadly that answers, the update is offered")
    func serverGoneAfterClosing() async throws {
        let world = try World()
        try await world.closeForUpdateAndReopen()
        world.server = nil
        await world.checkAndShow()
        #expect(world.model.presented?.version == "5.9")
        #expect(world.model.step == .offer)
    }

    @Test("Opened again offline, the unfinished update is looked up the next time")
    func offlineAfterClosing() async throws {
        let world = try World()
        try await world.closeForUpdateAndReopen()
        world.offline = true
        await world.checkAndShow()
        #expect(world.model.presented == nil)
        world.offline = false
        await world.checkAndShow()
        #expect(world.quits == 2)
    }

    @Test("Once the update is installed, the next check waits its day")
    func updated() async throws {
        let world = try World()
        try await world.closeForUpdateAndReopen(installedVersion: "5.9")
        await world.checkAndShow()
        #expect(world.model.presented == nil)
        #expect(world.fetches == 1)
    }

    @Test("An atvloadly that didn't install SmartTube is not remembered")
    func refusingServerIsNotRemembered() async throws {
        let world = try World()
        try world.startServer(failure: .notInstalledByIt)
        await world.install()
        world.restart()
        world.searches = []
        await world.install()
        #expect(world.searches.map(\.count) == [254])
    }

    @Test("Without an answer from atvloadly the app still closes for the install")
    func noAnswerStillClosesApp() async throws {
        let world = try World()
        try world.startServer()
        world.server?.unanswered = true
        await world.checkAndShow()
        await world.install()
        #expect(world.quits == 1)
    }

    @Test("Keep Watching leaves the app open")
    func keepWatching() async throws {
        let world = try World()
        try world.startServer(installing: true)
        await world.install()
        #expect(world.quits == 0)
    }
}
