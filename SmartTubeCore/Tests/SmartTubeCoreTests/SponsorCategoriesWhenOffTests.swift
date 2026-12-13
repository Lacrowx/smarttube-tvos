import Testing

@testable import SmartTubeCore

@Suite("SponsorBlock categories follow the setting")
struct SponsorCategoriesWhenOffTests {

    @Test("With SponsorBlock off no category is active, so nothing is fetched")
    func offMeansNoCategories() {
        var settings = AppSettings()
        settings.sponsorBlockActions = [.sponsor: .skip]
        settings.sponsorBlockEnabled = false
        #expect(settings.activeSponsorCategories.isEmpty)
    }

    @Test("With SponsorBlock on the categories with an action are active")
    func onKeepsCategories() {
        var settings = AppSettings()
        settings.sponsorBlockActions = [.sponsor: .skip, .intro: .nothing]
        settings.sponsorBlockEnabled = true
        #expect(settings.activeSponsorCategories == [.sponsor])
    }
}
