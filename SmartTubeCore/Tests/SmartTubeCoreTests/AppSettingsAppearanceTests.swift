import Foundation
import Testing

@testable import SmartTubeCore

@Suite("AppSettings appearance")
struct AppSettingsAppearanceTests {

    private func decode(_ json: String) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
    }

    @Test("Missing keys fall back to defaults")
    func missingKeysUseDefaults() throws {
        let settings = try decode("{}")
        #expect(settings.accentColor == .system)
    }

    @Test("Accent color round-trips", arguments: AppSettings.AccentColorChoice.allCases)
    func accentColorRoundTrip(choice: AppSettings.AccentColorChoice) throws {
        var settings = AppSettings()
        settings.accentColor = choice
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded.accentColor == choice)
    }

    @Test("Unknown accent color falls back to system")
    func unknownAccentColor() throws {
        #expect(try decode(#"{"accentColor": "chartreuse"}"#).accentColor == .system)
    }

    @Test("High-res thumbnails default off and decode when present")
    func highResThumbnails() throws {
        #expect(try decode("{}").highResThumbnails == false)
        #expect(try decode(#"{"highResThumbnails": true}"#).highResThumbnails == true)
    }

    @Test("The card size is saved")
    func cardSizeRoundTrip() throws {
        var settings = AppSettings()
        settings.cardSize = .large
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)).cardSize == .large)
    }

    @Test(
        "Compact thumbnails become small cards, else Home's card size is the app's",
        arguments: [
            (#"{}"#, CardSize.medium), (#"{"compactThumbnails": true, "tvHomeCardSize": "large"}"#, .small),
            (#"{"compactThumbnails": false, "tvHomeCardSize": "large"}"#, .large),
            (#"{"tvHomeCardSize": "huge"}"#, .medium), (#"{"cardSize": "medium", "compactThumbnails": true}"#, .medium),
        ])
    func cardSizeMigration(json: String, size: CardSize) throws {
        #expect(try decode(json).cardSize == size)
    }

    @Test("High-res fallback chain starts at hq720 and ends at mqdefault")
    func highResFallbackChain() {
        let names = Video(id: "abc", title: "t", channelTitle: "c").highResThumbnailFallbackURLs.map(
            \.lastPathComponent)
        #expect(names == ["hq720.jpg", "sddefault.jpg", "hqdefault.jpg", "mqdefault.jpg"])
    }
}
