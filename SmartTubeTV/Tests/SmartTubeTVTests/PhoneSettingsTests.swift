import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Settings on the phone page")
@MainActor
struct PhoneSettingsTests {
    private func change(_ json: String, _ settings: inout AppSettings) throws {
        try JSONDecoder().decode(PhoneSettingsChange.self, from: Data(json.utf8)).apply(to: &settings)
    }

    private func row(_ id: String, in settings: AppSettings) -> PhoneSettings.Row? {
        let page = PhoneSettings(settings)
        return (page.sections + [page.homeLook]).flatMap(\.rows).first { $0.id == id }
    }

    @Test("Every setting shows the value it is set to, for each of its options")
    func everySettingComesBack() {
        var settings = AppSettings()
        settings.deArrowEnabled = true
        let all = PhoneSetting.sections(for: settings) + [PhoneSetting.homeLook(for: settings)]
        for setting in all.flatMap(\.settings) {
            for option in 0..<(setting.options?.count ?? 2) {
                var changed = settings
                setting.set(&changed, option)
                #expect(setting.value(changed) == option, "\(setting.id)")
            }
        }
        #expect(Set(all.flatMap(\.settings).map(\.id)).count == all.flatMap(\.settings).count)
    }

    @Test("Videos per Line counts a line's cards as the TV does, also when they are compact")
    func videosPerLine() {
        var settings = AppSettings()
        #expect(row("Videos per Line", in: settings)?.options == ["3", "4", "5", "6"])
        settings.compactThumbnails = true
        #expect(row("Videos per Line", in: settings)?.options == ["5", "6", "7", "8"])
    }

    @Test("A switch and a choice change the setting they show")
    func setsValues() throws {
        var settings = AppSettings()
        try change(#"{"set":{"id":"Hide Shorts","value":1}}"#, &settings)
        try change(#"{"set":{"id":"Card Size","value":2}}"#, &settings)
        try change(#"{"set":{"id":"Thumbnails","value":1}}"#, &settings)
        #expect(settings.hideShorts)
        #expect(settings.tvHomeCardSize == .large)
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
        try change(#"{"addTopic":{"query":" Cooking ","order":"newest"}}"#, &settings)
        try change(#"{"addChannel":{"id":"UC1","title":"Some Channel"}}"#, &settings)
        try change(#"{"addTopic":{"query":"  ","order":"newest"}}"#, &settings)
        let rows = PhoneSettings(settings).homeRows
        #expect(
            rows.map(\.id) == [
                "playlists", "continueWatching", "subscriptions", "shorts", "topic.newest.cooking", "channel.UC1",
                "recommended",
            ])
        #expect(rows.filter { !$0.isOn }.map(\.id) == ["shorts"])
        #expect(rows.filter(\.isOwn).map(\.title) == ["Cooking", "Some Channel"])

        try change(#"{"removeRow":{"id":"channel.UC1"}}"#, &settings)
        try change(#"{"removeRow":{"id":"recommended"}}"#, &settings)
        #expect(
            PhoneSettings(settings).homeRows.map(\.id) == [
                "playlists", "continueWatching", "subscriptions", "shorts", "topic.newest.cooking", "recommended",
            ])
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
        #expect(PhoneSettings(settings).channelLists.first?.channels.map(\.title) == ["Alpha", "Beta"])
        try change(#"{"removeChannel":{"list":"blocked","id":"UC1"}}"#, &settings)
        #expect(settings.blockedChannels == ["UC2": "Alpha"])
    }
}
