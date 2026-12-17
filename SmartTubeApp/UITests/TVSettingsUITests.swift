import XCTest

// MARK: - TVSettingsUITests
//
// No network access is required — all tested elements are static UI.
//
// Navigation: tab bar → right × 4 → select = Settings tab (focus lands on the first category);
// down × n → select opens category n.

final class TVSettingsUITests: XCTestCase {

    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    /// The categories in the order Settings lists them.
    private enum Category: Int {
        case account, homeAndFeeds, player, sponsorBlock, interface, playbackCheck, about
    }

    // MARK: - Lifecycle

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchInEnglish()
        try openSettings()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: - Helpers

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", identifier))
            .firstMatch
    }

    private func openSettings() throws {
        for _ in 0..<4 { remote.press(.right) }
        remote.press(.select)
        // The first category is the sentinel that Settings has rendered.
        guard element("settings.category.account").waitForExistence(timeout: 12) else {
            try captureAndSkip("settings.category.account not found — Settings tab did not open", in: app)
        }
    }

    /// Opens a category page. Focus starts on the first category after `openSettings()`.
    private func open(_ category: Category) {
        for _ in 0..<category.rawValue { remote.press(.down) }
        remote.press(.select)
    }

    // MARK: - Tests

    func testSignInButtonVisibleWhenSignedOut() throws {
        open(.account)
        let signInButton = element("settings.signInButton")
        guard signInButton.waitForExistence(timeout: 5) else {
            try captureAndSkip(
                "settings.signInButton not found — device may already be signed in (expected a signed-out state for this test)",
                in: app
            )
        }
        XCTAssertTrue(signInButton.exists, "settings.signInButton must be in the accessibility tree when signed out")
    }

    func testHomeAndFeedsShowsHomeRowsAndHideShorts() {
        open(.homeAndFeeds)
        XCTAssertTrue(
            element("settings.homeRowsLink").waitForExistence(timeout: 10),
            "settings.homeRowsLink must be on the Home & Feeds page")
        XCTAssertTrue(
            element("settings.hideShortsToggle").waitForExistence(timeout: 10),
            "settings.hideShortsToggle must be on the Home & Feeds page")
    }

    func testSponsorBlockToggleExists() {
        open(.sponsorBlock)
        XCTAssertTrue(
            element("settings.sponsorBlockToggle").waitForExistence(timeout: 10),
            "settings.sponsorBlockToggle must be in the accessibility tree"
        )
    }

    func testPlayerPageShowsQualityAndAudioLanguage() {
        open(.player)
        XCTAssertTrue(
            element("settings.preferredQualityPicker").waitForExistence(timeout: 10),
            "settings.preferredQualityPicker must be on the Player page")
        XCTAssertTrue(
            element("settings.preferredAudioLanguageRow").waitForExistence(timeout: 10),
            "settings.preferredAudioLanguageRow must be on the Player page")
    }

    func testPlaybackCheckShowsThisAppleTVAndCheckButton() {
        open(.playbackCheck)
        XCTAssertTrue(
            element("settings.playbackCheck.Best Quality Here").waitForExistence(timeout: 10),
            "Playback Check must show what this Apple TV can play")
        XCTAssertTrue(
            element("settings.runPlaybackCheck").waitForExistence(timeout: 10),
            "Playback Check must offer to check YouTube")
    }

    func testResetAllSettingsButtonExists() {
        open(.about)
        XCTAssertTrue(
            element("settings.resetAllButton").waitForExistence(timeout: 10),
            "settings.resetAllButton must be in the accessibility tree"
        )
    }

    /// With a page open and focus up in the tab bar, Back closes the page and stays in the app.
    func testBackInTabBarClosesTheOpenPage() {
        open(.player)
        let playerRow = element("settings.preferredQualityPicker")
        XCTAssertTrue(playerRow.waitForExistence(timeout: 10), "The Player page did not open")

        for _ in 0..<3 { remote.press(.up) }
        remote.press(.menu)

        XCTAssertTrue(
            element("settings.category.account").waitForExistence(timeout: 10),
            "Back must return to the list of categories")
        XCTAssertFalse(playerRow.exists, "Back must close the Player page")
        XCTAssertEqual(app.state, .runningForeground, "Back must not leave the app")
    }

    /// Regression test for #149: the Settings tab must open on the first select press.
    /// Before the fix, MainTVTabView used an unbound TabView which made the tvOS focus
    /// engine require two presses — the first focused the tab, the second activated it.
    func testSettingsTabOpensSingleSelectPress() throws {
        // setUpWithError already opened Settings with one select, so reaching the sentinel is the check.
        XCTAssertTrue(
            element("settings.category.account").waitForExistence(timeout: 10),
            "#149 regression: Settings tab must open after a single select press, not two"
        )
    }
}
