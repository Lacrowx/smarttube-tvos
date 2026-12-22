import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Answers of the phone page", .serialized)
@MainActor
struct PhonePageAnswersTests {
    private let page: PhonePage
    private let settings: SettingsStore
    private let answers: PhonePageAnswers
    private let localSubscriptions: LocalSubscriptionStore

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: "PhonePageAnswersTests"))
        defaults.removePersistentDomain(forName: "PhonePageAnswersTests")
        page = PhonePage(defaults: defaults)
        localSubscriptions = LocalSubscriptionStore(suiteName: "PhonePageAnswersTests")
        settings = SettingsStore(defaults: defaults)
        // Signed out, with nothing of the app's own sign-in.
        let auth = AuthService(
            tokenManager: TokenManager(keychainService: "test-phone-page-\(UUID().uuidString)"),
            notificationCenter: NotificationCenter())
        answers = PhonePageAnswers(
            page: page, api: FakePlaybackAPI(), settings: settings, auth: auth,
            localSubscriptions: localSubscriptions)
    }

    private func ask(
        _ path: String, host: String = "192.168.1.5:8899", key: String? = nil, unlock: String = "", body: String? = nil
    ) async -> PhoneHTTPResponse {
        let headers = ["host": host, "x-key": key ?? page.key, "x-unlock": unlock]
        return await answers.response(
            to: PhoneHTTPRequest(
                method: body == nil ? "GET" : "POST", path: path, query: [:], headers: headers,
                body: Data((body ?? "").utf8)))
    }

    @Test("The page comes without the key, and doesn't hold it")
    func pageItself() async throws {
        let response = await ask("/", key: "")
        let html = try #require(String(data: response.body, encoding: .utf8))
        #expect(response.status == "200 OK")
        #expect(html.contains("<!doctype html>"))
        #expect(!html.contains(page.key))
        #expect(!html.contains("{{"))
    }

    @Test(
        "Everything else needs the key of the QR code",
        arguments: ["/api/now", "/api/settings", "/api/comments", "/api/chat", "/api/library", "/api/backup"])
    func wrongKey(path: String) async {
        #expect(await ask(path, key: "wrong").status == "401 Unauthorized")
        #expect(await ask(path, key: "wrong", body: #"{"reset":{}}"#).status == "401 Unauthorized")
    }

    @Test("A website's name that points here gets nothing")
    func foreignHost() async {
        #expect(await ask("/", host: "evil.example").status == "404 Not Found")
        #expect(await ask("/api/now", host: "evil.example").status == "404 Not Found")
    }

    @Test("Disconnecting the phones makes a new key")
    func connecting() async {
        let oldKey = page.key
        #expect(await ask("/api/now").status == "200 OK")
        page.disconnectPhones()
        #expect(page.key != oldKey)
        #expect(await ask("/api/now", key: oldKey).status == "401 Unauthorized")
    }

    @Test("A change is saved and answered with the new settings")
    func changesSettings() async {
        let response = await ask("/api/settings", body: #"{"set":{"id":"When a Video Ends","value":3}}"#)
        #expect(response.status == "200 OK")
        #expect(settings.settings.whenVideoEnds == .loop)
        settings.reset()
        #expect(await ask("/api/settings", body: "nonsense").status == "400 Bad Request")
    }

    @Test("A reset from the phone sets everything back, as the TV's does")
    func reset() async {
        settings.settings.whenVideoEnds = .loop
        #expect(await ask("/api/settings", body: #"{"reset":{}}"#).status == "200 OK")
        #expect(settings.settings == AppSettings())
    }

    @Test("A backup brings the settings back, without the PIN and with the phone page as it is")
    func backup() async throws {
        defer { settings.reset() }
        settings.settings.settingsPINHash = SettingsPINHasher.hash("1234")
        settings.settings.cardSize = .large
        settings.settings.blockedChannels = ["UC1": "One"]
        settings.settings.tvHomeLayout.add(.topic("Cooking", order: .newest, period: .week))
        let saved = settings.settings
        let unlocked = await ask("/api/unlock", body: #"{"pin":"1234"}"#)
        let token = try #require(try JSONDecoder().decode([String: String].self, from: unlocked.body)["token"])
        let file = try #require(
            String(data: await ask("/api/backup", unlock: token).body, encoding: .utf8))
        #expect(!file.contains("settingsPINHash"))

        settings.reset()
        settings.settings.phonePageEnabled = !saved.phonePageEnabled
        #expect(await ask("/api/backup", body: file).status == "200 OK")
        var expected = saved
        expected.settingsPINHash = nil
        expected.phonePageEnabled = !saved.phonePageEnabled
        #expect(settings.settings == expected)
    }

    @Test("A backup brings back the channels followed without an account; those followed since stay")
    func backupOfFollowedChannels() async throws {
        await localSubscriptions.follow(LocalChannel(id: "UC1", title: "One"))
        let file = try #require(String(data: await ask("/api/backup").body, encoding: .utf8))
        await localSubscriptions.unfollow(channelId: "UC1")
        await localSubscriptions.follow(LocalChannel(id: "UC2", title: "Two"))
        #expect(await ask("/api/backup", body: file).status == "200 OK")
        #expect(await localSubscriptions.allChannels().map(\.title) == ["One", "Two"])
    }

    @Test("A backup from before followed channels were saved still brings the settings back")
    func olderBackup() async {
        defer { settings.reset() }
        #expect(await ask("/api/backup", body: #"{"smartTubeSettings":{"cardSize":"large"}}"#).status == "200 OK")
        #expect(settings.settings.cardSize == .large)
    }

    @Test(
        "A file without SmartTube's settings changes nothing",
        arguments: ["{}", "[]", "nonsense", #"{"cardSize":"small"}"#, #"{"smartTubeSettings":null}"#])
    func foreignBackup(file: String) async {
        defer { settings.reset() }
        settings.settings.cardSize = .large
        #expect(await ask("/api/backup", body: file).status == "400 Bad Request")
        #expect(settings.settings.cardSize == .large)
    }

    @Test("With a Settings PIN the settings stay locked until the phone has typed it")
    func settingsPIN() async throws {
        settings.settings.settingsPINHash = SettingsPINHasher.hash("1234")
        defer { settings.reset() }
        #expect(await ask("/api/settings").status == "423 Locked")
        #expect(await ask("/api/settings", body: #"{"reset":{}}"#).status == "423 Locked")
        #expect(await ask("/api/library").status == "423 Locked")
        #expect(await ask("/api/backup").status == "423 Locked")
        #expect(await ask("/api/backup", body: #"{"smartTubeSettings":{}}"#).status == "423 Locked")
        #expect(await ask("/api/now").status == "200 OK")

        let wrong = await ask("/api/unlock", body: #"{"pin":"0000"}"#)
        #expect(String(data: wrong.body, encoding: .utf8)?.contains("token") == false)
        let right = await ask("/api/unlock", body: #"{"pin":"1234"}"#)
        let token = try #require(try JSONDecoder().decode([String: String].self, from: right.body)["token"])
        #expect(await ask("/api/settings", unlock: token).status == "200 OK")
        answers.now = { .now + .seconds(599) }
        #expect(await ask("/api/settings", unlock: token).status == "200 OK")
        answers.now = { .now + .seconds(1300) }
        #expect(await ask("/api/settings", unlock: token).status == "423 Locked")
        answers.now = { .now }

        settings.settings.settingsPINHash = SettingsPINHasher.hash("9999")
        #expect(await ask("/api/settings", unlock: token).status == "423 Locked")
    }

    @Test("Leaving the app locks the settings again")
    func leavingTheApp() async throws {
        settings.settings.settingsPINHash = SettingsPINHasher.hash("1234")
        defer { settings.reset() }
        let right = await ask("/api/unlock", body: #"{"pin":"1234"}"#)
        let token = try #require(try JSONDecoder().decode([String: String].self, from: right.body)["token"])
        answers.lockSettings()
        #expect(await ask("/api/settings", unlock: token).status == "423 Locked")
    }

    @Test(
        "A channel or playlist from the library is marked as added by the row or entry it became",
        arguments: [
            (PhonePageAnswers.LibraryItem.channel("UC1", "Channel"), "addChannel", "homeRows"),
            (PhonePageAnswers.LibraryItem.playlist("PL1", "Playlist"), "addPlaylist", "homeRows"),
            (PhonePageAnswers.LibraryItem.channel("UC1", "Channel"), "addSidebarChannel", "pinnedEntries"),
            (PhonePageAnswers.LibraryItem.playlist("PL1", "Playlist"), "addSidebarPlaylist", "pinnedEntries"),
        ])
    func libraryRows(item: PhonePageAnswers.LibraryItem, command: String, list: String) async throws {
        defer { settings.reset() }
        let body = String(data: try JSONEncoder().encode([command: item]), encoding: .utf8)
        let answer = await ask("/api/settings", body: body)
        let rows = try JSONSerialization.jsonObject(with: answer.body) as? [String: Any]
        let ids = (rows?[list] as? [[String: Any]])?.compactMap { $0["id"] as? String }
        #expect(ids?.contains(item.rowId) == true)
    }

    @Test("Only a stream that is live now has the live chat", arguments: [true, false])
    func liveNow(isLiveNow: Bool) async throws {
        let player = PlaybackViewModel()
        var video = PlaybackFixtures.video("stream")
        video.isLive = true
        player.currentVideo = video
        player.playerInfo = PlayerInfo(
            video: video, formats: [], hlsURL: nil, dashURL: nil, captionTracks: [], trackingURLs: nil, endCards: [],
            isLiveNow: isLiveNow)
        answers.playerOpened(player)
        let now = try JSONSerialization.jsonObject(with: await ask("/api/now").body) as? [String: Any]
        #expect(now?["isLive"] as? Bool == isLiveNow)
    }

    @Test("The video is the one of the player opened last, and of the one below once that is gone")
    func nowPlaying() async throws {
        func title() async throws -> String? {
            let now = try JSONSerialization.jsonObject(with: await ask("/api/now").body) as? [String: Any]
            return now?["videoId"] as? String
        }
        #expect(try await title() == nil)
        let first = PlaybackViewModel()
        first.currentVideo = PlaybackFixtures.video("first")
        answers.playerOpened(first)
        do {
            let second = PlaybackViewModel()
            second.currentVideo = PlaybackFixtures.video("second")
            answers.playerOpened(second)
            #expect(try await title() == "second")
        }
        #expect(try await title() == "first")
    }
}
