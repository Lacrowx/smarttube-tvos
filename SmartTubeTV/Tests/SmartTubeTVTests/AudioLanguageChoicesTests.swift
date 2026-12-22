import Testing

@testable import SmartTubeTV

@Suite("Preferred Audio Language choices")
@MainActor
struct AudioLanguageChoicesTests {
    @Test(
        "The app's languages are on offer",
        arguments: [
            "ar", "de", "en", "es", "fr", "hi", "hr", "id", "it", "ja", "ko", "pt-BR", "ru", "sr", "tr", "zh-Hans",
        ])
    func appLanguages(code: String) {
        #expect(SettingsView.audioLanguageCodes.contains(code))
    }

    @Test("The video's own track comes first, then the languages by name")
    func order() {
        let names = SettingsView.audioLanguageCodes.map(SettingsView.audioLanguageName)
        #expect(names.prefix(3) == ["Original", "Arabic", "Bangla"])
        #expect(names.suffix(2) == ["Ukrainian", "Vietnamese"])
        #expect(SettingsView.audioLanguageName("pt-BR") == "Portuguese (Brazil)")
    }
}
