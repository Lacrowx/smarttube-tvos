import Foundation
import Testing

@testable import SmartTubeIOSCore

@Suite("Up button skips to the next chapter")
struct UpSkipsToNextChapterSettingTests {

    @Test func isOffByDefault() {
        #expect(AppSettings().upSkipsToNextChapter == false)
    }

    @Test func survivesASaveAndLoad() throws {
        var settings = AppSettings()
        settings.upSkipsToNextChapter = true
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).upSkipsToNextChapter == true)
    }

    @Test func settingsSavedBeforeItExistedLoadWithItOff() throws {
        var json = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(AppSettings())) as? [String: Any])
        json.removeValue(forKey: "upSkipsToNextChapter")
        let data = try JSONSerialization.data(withJSONObject: json)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).upSkipsToNextChapter == false)
    }
}
