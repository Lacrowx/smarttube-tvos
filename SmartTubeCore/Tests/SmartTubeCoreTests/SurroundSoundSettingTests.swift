import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Surround Sound setting")
struct SurroundSoundSettingTests {

    @Test func isOnByDefault() {
        #expect(AppSettings().surroundSound)
    }

    @Test func survivesASaveAndLoad() throws {
        var settings = AppSettings()
        settings.surroundSound = false
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).surroundSound == false)
    }

    @Test func settingsSavedBeforeItExistedLoadWithItOn() throws {
        var json = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(AppSettings())) as? [String: Any])
        json.removeValue(forKey: "surroundSound")
        let data = try JSONSerialization.data(withJSONObject: json)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).surroundSound)
    }
}
