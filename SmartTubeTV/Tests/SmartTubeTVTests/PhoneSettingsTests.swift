import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Settings on the phone page")
@MainActor
struct PhoneSettingsTests {
    private func change(_ json: String, _ settings: inout AppSettings) throws {
        let store = SettingsStore(defaults: try #require(UserDefaults(suiteName: "PhoneSettingsTests")))
        store.settings = settings
        try JSONDecoder().decode(PhoneSettingsChange.self, from: Data(json.utf8)).apply(to: store)
        settings = store.settings
    }

    private func row(_ id: String, in settings: AppSettings) -> PhoneSettings.Row? {
        let page = PhoneSettings(settings)
        return (page.sections + [page.interface, page.homeLook, page.topShelf, page.sidebarLook]).flatMap(\.rows).first
        { $0.id == id }
    }

    @Test("Every setting shows the value it is set to, for each of its options")
    func everySettingComesBack() {
        var settings = AppSettings()
        settings.deArrowEnabled = true
        let all = PhoneSetting.all(for: settings)
        for setting in all.flatMap(\.settings) {
            for option in 0..<(setting.options?.count ?? 2) {
                var changed = settings
                setting.set(&changed, option)
                #expect(setting.value(changed) == option, "\(setting.id)")
            }
        }
        #expect(Set(all.flatMap(\.settings).map(\.id)).count == all.flatMap(\.settings).count)
    }

    /// What no `PhoneSetting` changes. Home's rows, the sidebar's entries and the channel lists have changes
    /// of their own; the PIN and the phone page itself stay on the TV; the player keeps the others as last
    /// used, and no screen changes `controlsHideTimeout`.
    private static let notPhoneSettings: Set<String> = [
        "tvHomeLayout", "tvSidebarLayout", "blockedChannels", "sponsorBlockExcludedChannels",
        "settingsPINHash", "phonePageEnabled",
        "audioOnlyMode", "preferredCaptionLanguage", "queueShuffleEnabled", "channelPlaybackSpeeds",
        "channelPlaybackSpeedNames", "controlsHideTimeout",
    ]

    @Test("Every setting is on the phone page, but those that have a reason not to be")
    func everySettingIsOnThePhone() {
        var settings = AppSettings()
        settings.deArrowEnabled = true
        let all = PhoneSetting.all(for: settings)
        var reached = Set<String>()
        for setting in all.flatMap(\.settings) {
            for option in 0..<(setting.options?.count ?? 2) {
                var changed = settings
                setting.set(&changed, option)
                reached.formUnion(Self.properties(changedFrom: settings, to: changed))
            }
        }
        let properties = Set(Mirror(reflecting: settings).children.compactMap(\.label))
        #expect(properties.subtracting(reached) == Self.notPhoneSettings)
    }

    /// The names of the properties of `new` whose values differ from `old`'s.
    private static func properties(changedFrom old: AppSettings, to new: AppSettings) -> Set<String> {
        let before = Dictionary(
            uniqueKeysWithValues: Mirror(reflecting: old).children.compactMap { child in
                child.label.map { ($0, String(describing: child.value)) }
            })
        return Set(
            Mirror(reflecting: new).children.compactMap { child in
                guard let label = child.label, before[label] != String(describing: child.value) else { return nil }
                return label
            })
    }

    @Test("The Top Shelf has a switch per row of Home, without playlists and Shorts, or a choice per spot of the mix")
    func topShelf() throws {
        var settings = AppSettings()
        let topic = HomeRowSource.topic("Cooking", order: .newest)
        settings.tvHomeLayout.add(topic)
        settings.tvHomeLayout.edit(topic, to: topic, name: "Recipes")
        let names = ["Continue Watching", "New from Subscriptions", "Recipes", "Recommended for You"]
        let rows = PhoneSettings(settings).topShelf.rows
        #expect(rows.map(\.title) == ["One Mixed Row"] + names)
        #expect(rows.map(\.value) == [0, 1, 1, 0, 0])
        try change(#"{"set":{"id":"topShelf.topic.newest.cooking","value":1}}"#, &settings)
        #expect(settings.tvTopShelf.rows == ["continueWatching", "subscriptions", "topic.newest.cooking"])

        try change(#"{"set":{"id":"One Mixed Row","value":1}}"#, &settings)
        try change(#"{"set":{"id":"Second Video","value":2}}"#, &settings)
        let mix = PhoneSettings(settings).topShelf.rows
        #expect(mix.map(\.title) == ["One Mixed Row", "First Video", "Second Video", "Third Video"])
        #expect(mix.map(\.options) == [nil, names, names, names])
        #expect(mix.map(\.value) == [1, 3, 2, 1])
    }

    @Test("Videos per Line counts a line's cards as the TV does, also when they are small or large")
    func videosPerLine() {
        var settings = AppSettings()
        #expect(row("Videos per Line", in: settings)?.options == ["3", "4", "5", "6"])
        settings.cardSize = .small
        #expect(row("Videos per Line", in: settings)?.options == ["5", "6", "7", "8"])
        settings.cardSize = .large
        #expect(row("Videos per Line", in: settings)?.options == ["2", "3", "4", "5"])
    }

    @Test("A switch and a choice change the setting they show")
    func setsValues() throws {
        var settings = AppSettings()
        try change(#"{"set":{"id":"Hide Shorts","value":1}}"#, &settings)
        try change(#"{"set":{"id":"Card Size","value":2}}"#, &settings)
        try change(#"{"set":{"id":"High-Resolution Thumbnails","value":1}}"#, &settings)
        #expect(settings.hideShorts)
        #expect(settings.cardSize == .large)
        #expect(settings.highResThumbnails)
        #expect(row("Card Size", in: settings)?.value == 2)
    }

    @Test(
        "An option or a setting that doesn't exist changes nothing",
        arguments: [
            #"{"set":{"id":"Card Size","value":3}}"#, #"{"set":{"id":"Card Size","value":-1}}"#,
            #"{"set":{"id":"Hide Shorts","value":2}}"#, #"{"set":{"id":"settingsPINHash","value":0}}"#,
        ])
    func unknownValue(json: String) throws {
        var settings = AppSettings()
        try change(json, &settings)
        #expect(settings == AppSettings())
    }

    @Test("SponsorBlock's categories show only while it is on")
    func sponsorBlockOff() {
        var settings = AppSettings()
        #expect(row("sponsorBlock.sponsor", in: settings) != nil)
        settings.sponsorBlockEnabled = false
        #expect(row("sponsorBlock.sponsor", in: settings) == nil)
    }

    @Test("Home's rows move, switch off, and the viewer's own come and go")
    func homeRows() throws {
        var settings = AppSettings()
        try change(#"{"moveRow":{"id":"playlists","toPlaceOf":"continueWatching"}}"#, &settings)
        try change(#"{"switchRow":{"id":"shorts","isOn":false}}"#, &settings)
        try change(#"{"addTopic":{"query":" Cooking ","order":"newest","period":"month"}}"#, &settings)
        try change(#"{"addChannel":{"id":"UC1","title":"Some Channel"}}"#, &settings)
        try change(#"{"addTopic":{"query":"  ","order":"newest","period":"month"}}"#, &settings)
        let rows = PhoneSettings(settings).homeRows
        #expect(
            rows.map(\.id) == [
                "playlists", "continueWatching", "subscriptions", "shorts", "topic.newest.cooking", "channel.UC1",
                "recommended",
            ])
        #expect(rows.filter { !$0.isOn }.map(\.id) == ["shorts"])
        #expect(rows.filter(\.isOwn).map(\.title) == ["Cooking", "Some Channel"])

        try change(#"{"renameRow":{"id":"channel.UC1","name":"Mine"}}"#, &settings)
        #expect(PhoneSettings(settings).homeRows.filter(\.isOwn).map(\.title) == ["Cooking", "Mine"])
        try change(#"{"renameRow":{"id":"channel.UC1","name":""}}"#, &settings)
        #expect(PhoneSettings(settings).homeRows.filter(\.isOwn).map(\.title) == ["Cooking", "Some Channel"])

        try change(#"{"removeRow":{"id":"channel.UC1"}}"#, &settings)
        try change(#"{"removeRow":{"id":"recommended"}}"#, &settings)
        #expect(
            PhoneSettings(settings).homeRows.map(\.id) == [
                "playlists", "continueWatching", "subscriptions", "shorts", "topic.newest.cooking", "recommended",
            ])
    }

    @Test("The sidebar's entries move, switch off, and pinned ones can be removed")
    func sidebarEntries() throws {
        var settings = AppSettings()
        settings.setInSidebar(true, .video(id: "v1", title: "A Video"))
        try change(#"{"set":{"id":"Group Pinned Entries","value":0}}"#, &settings)
        try change(#"{"moveSidebarEntry":{"id":"video.v1","toPlaceOf":"home"}}"#, &settings)
        try change(#"{"switchSidebarEntry":{"id":"search","isOn":false}}"#, &settings)
        let entries = PhoneSettings(settings).sidebarEntries
        #expect(
            entries.map(\.id) == [
                "video.v1", "home", "search", "subscriptions", "history", "playlists", "channels", "live",
            ])
        #expect(entries.filter { !$0.isOn }.map(\.id) == ["search"])
        #expect(entries.filter(\.isOwn).map(\.title) == ["A Video"])
        #expect(PhoneSettings(settings).pinnedEntries.isEmpty)

        try change(#"{"removeSidebarEntry":{"id":"video.v1"}}"#, &settings)
        try change(#"{"removeSidebarEntry":{"id":"home"}}"#, &settings)
        #expect(
            PhoneSettings(settings).sidebarEntries.map(\.id) == [
                "home", "search", "subscriptions", "history", "playlists", "channels", "live",
            ])
    }

    @Test("Grouped, the pinned entries are a list of their own, and nothing moves between the lists")
    func groupedSidebarEntries() throws {
        var settings = AppSettings()
        settings.setInSidebar(true, .video(id: "v1", title: "A Video"))
        settings.setInSidebar(true, .channel(id: "UC1", title: "One"))
        try change(#"{"moveSidebarEntry":{"id":"video.v1","toPlaceOf":"home"}}"#, &settings)
        try change(#"{"moveSidebarEntry":{"id":"channel.UC1","toPlaceOf":"video.v1"}}"#, &settings)
        let page = PhoneSettings(settings)
        #expect(
            page.sidebarEntries.map(\.id) == [
                "home", "search", "subscriptions", "history", "playlists", "channels", "live",
            ])
        #expect(page.pinnedEntries.map(\.id) == ["channel.UC1", "video.v1"])
    }

    @Test("Hide Shorts takes the Shorts row off the list")
    func hiddenShorts() {
        var settings = AppSettings()
        settings.hideShorts = true
        #expect(!PhoneSettings(settings).homeRows.contains { $0.id == "shorts" })
    }

    @Test("A blocked channel can be taken off its list")
    func blockedChannels() throws {
        var settings = AppSettings()
        settings.blockedChannels = ["UC1": "Beta", "UC2": "Alpha"]
        #expect(
            PhoneSettings(settings).channelLists.first { $0.list == .blocked }?.channels.map(\.title) == [
                "Alpha", "Beta",
            ])
        try change(#"{"removeChannel":{"list":"blocked","id":"UC1"}}"#, &settings)
        #expect(settings.blockedChannels == ["UC2": "Alpha"])
    }

    @Test("A channel's remembered speed can be forgotten")
    func channelSpeeds() throws {
        var settings = AppSettings()
        settings.channelPlaybackSpeeds = ["UC1": 1.25, "UC2": 2]
        settings.channelPlaybackSpeedNames = ["UC1": "One"]
        let list = PhoneSettings(settings).channelLists.first { $0.list == .speeds }
        #expect(list?.channels.map(\.title) == ["UC2 · 2×", "One · \(1.25.formatted())×"])
        try change(#"{"removeChannel":{"list":"speeds","id":"UC1"}}"#, &settings)
        #expect(settings.channelPlaybackSpeeds == ["UC2": 2])
        #expect(settings.channelPlaybackSpeedNames.isEmpty)
    }

    @Test("A reset from the phone leaves the phone page as it is", arguments: [true, false])
    func resetKeepsThePhonePage(isOn: Bool) throws {
        var settings = AppSettings()
        settings.phonePageEnabled = isOn
        settings.surroundSound = false
        try change(#"{"reset": {}}"#, &settings)
        #expect(settings.phonePageEnabled == isOn)
        #expect(settings.surroundSound)
    }
}
