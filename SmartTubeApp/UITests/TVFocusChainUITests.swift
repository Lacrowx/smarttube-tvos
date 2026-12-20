import XCTest

// MARK: - TVFocusChainUITests
//
// Verifies the tvOS focus chain in the Home tab:
//   Launch → featured card → ↓ … → first video card → (select) → Video plays
//   First video card → ↑ … → featured card (no video plays)
//   Featured card → → → next featured video, focus stays on the card; ← → back, then the sidebar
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

    /// Once the sidebar has closed after launch, the featured card has focus.
    private func waitForFeaturedFocus() throws {
        XCTAssertTrue(homeFeed.waitForExistence(timeout: 15), "home.feed must appear")
        guard featuredPlay.waitForExistence(timeout: 20) else {
            try captureAndSkip("No featured video — network unavailable or feed empty", in: app)
        }
        waitForSidebarToClose(in: app)
        XCTAssertTrue(
            app.focusedElement("home.featured.play").waitForExistence(timeout: 5),
            "home.featured.play must have focus after launch")
    }

    /// Moves focus from the featured card down to the first video card.
    /// Signed out, the sign-in banner, Shorts and the Recommended filter come before it, and the
    /// card joins the accessibility tree only once it is scrolled into view. Returns the number
    /// of presses from the featured card.
    private func moveDownToFirstVideoCard() throws -> Int {
        try waitForFeaturedFocus()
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

    func testLaunchFocusesFeaturedPlay() throws {
        try waitForFeaturedFocus()
    }

    func testRightOnFeaturedShowsNextVideo() throws {
        try waitForFeaturedFocus()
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

    // MARK: - Sidebar

    func testLeftOnFeaturedStepsBackThenOpensSidebar() throws {
        try waitForFeaturedFocus()
        let first = featuredPlay.label
        remote.press(.right)
        let moved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", first), object: featuredPlay)
        XCTAssertEqual(
            XCTWaiter().wait(for: [moved], timeout: 5), .completed, "→ must show the next featured video")

        remote.press(.left)
        let back = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@ AND hasFocus == true", first), object: featuredPlay)
        XCTAssertEqual(
            XCTWaiter().wait(for: [back], timeout: 5), .completed,
            "← must show the previous featured video and keep focus on the card")

        remote.press(.left)
        XCTAssertTrue(app.sidebarItem(.home).waitForExistence(timeout: 5), "← on the first video must open the sidebar")
    }

    func testSidebarOpensAfterScrollingSettings() throws {
        try openSection(.settings, in: app)
        for _ in 0..<12 { remote.press(.down) }
        try openSidebar(in: app)
        XCTAssertTrue(app.sidebarItem(.settings).exists, "The sidebar must open on the section that is open")
    }

    func testAccountBelowTheSectionsOpensSignIn() throws {
        try openSidebar(in: app)
        let account = app.focusedElement("sidebar.account")
        for _ in 0..<SidebarSection.allCases.count where !account.exists { press(.down, in: app, timeout: 1) }
        XCTAssertTrue(account.exists, "↓ must reach the account at the bottom of the sidebar")
        remote.press(.select)
        XCTAssertTrue(
            app.focusedElement("signIn.userCode").waitForExistence(timeout: 20), "The account must open Sign In")
    }
}
