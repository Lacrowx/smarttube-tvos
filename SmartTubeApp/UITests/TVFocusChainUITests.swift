import XCTest

// MARK: - TVFocusChainUITests
//
// Verifies the tvOS focus chain in the Home tab:
//   Tab bar → ↓ → featured card → ↓ → first row → (select) → Video plays
//   First row → ↑ → featured card (no video plays)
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

    private func waitForVideoCards(timeout: TimeInterval = 20) -> Bool {
        let predicate = NSPredicate(format: "identifier BEGINSWITH 'video.card.'")
        let cards = app.descendants(matching: .any).matching(predicate)
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "count > 0"),
            object: cards
        )
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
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

    func testDownTwiceEntersRowAndSelectPlaysVideo() throws {
        XCTAssertTrue(homeFeed.waitForExistence(timeout: 15), "home.feed must appear")
        guard waitForVideoCards(timeout: 20), featuredPlay.waitForExistence(timeout: 10) else {
            try captureAndSkip("No video cards loaded within 20 s — network unavailable or feed empty", in: app)
        }

        press(.down, in: app)
        remote.press(.down)
        XCTAssertTrue(
            app.focusedElement(prefix: "video.card.").waitForExistence(timeout: 5),
            "A video card must have focus after two ↓")

        remote.press(.select)
        XCTAssertTrue(
            titleLabel.waitForExistence(timeout: 15),
            "player.titleLabel must appear after pressing down twice and select — "
                + "focus chain is broken (focus did not reach a row)"
        )
    }

    func testUpFromRowReturnsToFeaturedWithoutPlaying() throws {
        XCTAssertTrue(homeFeed.waitForExistence(timeout: 15), "home.feed must appear")
        guard waitForVideoCards(timeout: 20), featuredPlay.waitForExistence(timeout: 10) else {
            try captureAndSkip("No video cards loaded within 20 s — network unavailable or feed empty", in: app)
        }

        press(.down, in: app)
        remote.press(.down)
        XCTAssertTrue(
            app.focusedElement(prefix: "video.card.").waitForExistence(timeout: 5),
            "A video card must have focus after two ↓")
        remote.press(.up)

        XCTAssertTrue(
            app.focusedElement("home.featured.play").waitForExistence(timeout: 5),
            "home.featured.play must have focus after ↑ from the first row")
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
