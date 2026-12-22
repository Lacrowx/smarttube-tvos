import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - AppSettingsTests

@Suite("App Settings")
struct AppSettingsTests {

    @Test func defaultSettings() {
        let settings = AppSettings()
        #expect(settings.preferredQuality == .auto)
        #expect(settings.playbackSpeed == 1.0)
        #expect(settings.whenVideoEnds == .playNext)
        #expect(settings.sponsorBlockEnabled)
        #expect(!settings.deArrowEnabled)
        #expect(!settings.phonePageEnabled)
        #expect(settings.themeName == .system)
        #expect(settings.preferredAudioLanguage == nil)
    }

    @Test func settingsEncodeDecode() throws {
        var settings = AppSettings()
        settings.preferredQuality = .q1080
        settings.playbackSpeed = 1.5
        settings.sponsorBlockEnabled = false

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)

        #expect(decoded.preferredQuality == AppSettings.VideoQuality.q1080)
        #expect(decoded.playbackSpeed == 1.5)
        #expect(!decoded.sponsorBlockEnabled)
    }
}
