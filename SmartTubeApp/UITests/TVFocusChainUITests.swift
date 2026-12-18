import XCTest

// MARK: - TVFocusChainUITests
//
// Verifies the tvOS focus chain in the Home tab:
//   Tab bar → ↓ → featured card → ↓ … → first video card → (select) → Video plays
//   First video card → ↑ … → featured card (no video plays)
//   Featured card → → → next featured video, focus stays on the card
//
// Run against the "SmartTube tvOS" tvOS target.

final class TVFocusChainUITests: XCTestCase {

    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    // MARK: - Lifecycle

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchInEnglish()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: - Helpers

    private var homeFeed: XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'home.feed'"))
            .firstMatch
    }

    private var titleLabel: XCUIElement {
        app.staticTexts["player.titleLabel"].firstMatch
    }

    /// Moves focus from the tab bar to the featured card, then down to the first video card.
    /// Signed out, the sign-in banner, Shorts and the Recommended filter come before it, and the
    /// card joins the accessibility tree only once it is scrolled into view. Returns the number
    /// of presses from the featured card.
    private func moveDownToFirstVideoCard() throws -> Int {
        XCTAssertTrue(homeFeed.waitForExistence(timeout: 15), "home.feed must appear")
        guard featuredPlay.waitForExistence(timeout: 20) else {
            try captureAndSkip("No featured video — network unavailable or feed empty", in: app)
        }
        press(.down, in: app)
        XCTAssertTrue(
            app.focusedElement("home.featured.play").waitForExistence(timeout: 5),
            "home.featured.play must have focus after one ↓")

        let card = app.focusedElement(prefix: "video.card.")
        var presses = 0
        while !card.exists, presses < 8, press(.down, in: app) { presses += 1 }
        guard card.exists else {
            try captureAndFail("↓ from the featured card reached no video card", in: app)
        }
        return presses
    }

    // MARK: - Tests

    private func hasFocus(_ identifier: String) -> Bool {
        let pred = NSPredicate(format: "identifier == %@ AND hasFocus == true", identifier)
        return app.descendants(matching: .any).matching(pred).firstMatch.exists
    }

    private var featuredPlay: XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'home.featured.play'"))
            .firstMatch
    }

    func testDownOneFocusesFeaturedPlay() throws {
        XCTAssertTrue(homeFeed.waitForExistence(timeout: 15), "home.feed must appear")
        guard featuredPlay.waitForExistence(timeout: 20) else {
            try captureAndSkip("No featured video — network unavailable or feed empty", in: app)
        }

        remote.press(.down)

        XCTAssertTrue(
            app.focusedElement("home.featured.play").waitForExistence(timeout: 5),
            "home.featured.play must have focus after one ↓")
    }

    func testRightOnFeaturedShowsNextVideo() throws {
        XCTAssertTrue(homeFeed.waitForExistence(timeout: 15), "home.feed must appear")
        guard featuredPlay.waitForExistence(timeout: 20) else {
            try captureAndSkip("No featured video — network unavailable or feed empty", in: app)
        }

        remote.press(.down)
        XCTAssertTrue(
            app.focusedElement("home.featured.play").waitForExistence(timeout: 5),
            "home.featured.play must have focus after one ↓")
        let before = featuredPlay.label

        remote.press(.right)
        let nextVideo = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", before), object: featuredPlay)
        XCTAssertEqual(
            XCTWaiter().wait(for: [nextVideo], timeout: 5), .completed, "→ must show the next featured video")

        XCTAssertTrue(hasFocus("home.featured.play"), "Focus must stay on the featured card after →")
        XCTAssertFalse(titleLabel.exists, "→ must not play a video")
    }

    func testDownReachesVideoCardAndSelectPlaysVideo() throws {
        _ = try moveDownToFirstVideoCard()

        remote.press(.select)
        XCTAssertTrue(
            titleLabel.waitForExistence(timeout: 15),
            "player.titleLabel must appear after select on a video card")
    }

    func testUpFromRowReturnsToFeaturedWithoutPlaying() throws {
        let presses = try moveDownToFirstVideoCard()
        for _ in 0..<presses { press(.up, in: app) }

        XCTAssertTrue(
            app.focusedElement("home.featured.play").waitForExistence(timeout: 5),
            "home.featured.play must have focus after as many ↑ as ↓ led to the video card")
        XCTAssertFalse(titleLabel.exists, "player.titleLabel must NOT appear — moving focus must not play a video")
    }

    // MARK: - Settings nav bar regression (task-102 / gh-34)

    /// Regression: scrolling Settings must not leave the tab bar stuck transparent (nav bar animation conflict).
    func testSettingsTabBarVisibleAfterScrollDownAndUp() throws {
        for _ in 0..<4 { remote.press(.right) }
        remote.press(.select)

        let accountCategory = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'settings.category.account'"))
            .firstMatch
        guard accountCategory.waitForExistence(timeout: 10) else {
            try captureAndFail("settings.category.account not found — Settings did not open", in: app)
        }

        for _ in 0..<12 { remote.press(.down) }
        let settingsTabButton = app.buttons["Settings"].firstMatch
        let inList = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasFocus == false"), object: settingsTabButton)
        XCTAssertEqual(
            XCTWaiter().wait(for: [inList], timeout: 5), .completed, "↓ must move focus into the Settings list")

        for _ in 0..<15 { remote.press(.up) }

        // The presses are processed after they are sent; wait until focus is back on the tab.
        let tabFocused = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasFocus == true"), object: settingsTabButton)
        _ = XCTWaiter().wait(for: [tabFocused], timeout: 10)
        XCTAssertTrue(
            settingsTabButton.waitForExistence(timeout: 5),
            "Settings tab bar button must exist after scroll-down-then-up"
        )
        // `isHittable` is always false for tab items built with the Tab API; focus can only
        // reach the tab bar while it is visible, so focus is the check.
        XCTAssertTrue(
            settingsTabButton.hasFocus,
            "Settings tab bar button must take focus after scroll-down-then-up — regression for issue #102 / gh-34"
        )
    }
}
