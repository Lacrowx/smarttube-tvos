import XCTest

// MARK: - TVHomeFeedUITests
//
// Run against the "SmartTube tvOS" tvOS scheme:
//   xcodebuild test -workspace SmartTube.xcworkspace -scheme "SmartTube tvOS"
//     -destination "id=<simulator-udid>"
//     -only-testing:SmartTubeTVUITests/TVHomeFeedUITests

final class TVHomeFeedUITests: XCTestCase {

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

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", identifier))
            .firstMatch
    }

    private func waitForAny(prefix: String, timeout: TimeInterval = 20) -> Bool {
        let predicate = NSPredicate(format: "identifier BEGINSWITH %@", prefix)
        let matches = app.descendants(matching: .any).matching(predicate)
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count > 0"), object: matches)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    // MARK: - Tests

    func testHomeFeedLoadsWithinTimeout() throws {
        XCTAssertTrue(element("home.feed").waitForExistence(timeout: 15), "home.feed must appear within 15 s of launch")
    }

    func testVideoCardsPopulateHomeFeed() throws {
        XCTAssertTrue(element("home.feed").waitForExistence(timeout: 15), "home.feed must appear")
        guard element("home.featured.play").waitForExistence(timeout: 20) else {
            try captureAndSkip("No featured videos — network unavailable or feed empty", in: app)
        }
        guard focusVideoCard(in: app) != nil else {
            try captureAndFail("The feed loaded, but Down reached no video card", in: app)
        }
    }

    func testFeaturedAndRowsAppear() throws {
        XCTAssertTrue(element("home.feed").waitForExistence(timeout: 15), "home.feed must appear")
        guard element("home.featured").waitForExistence(timeout: 20) else {
            try captureAndSkip("No featured videos — network unavailable or feed empty", in: app)
        }
        XCTAssertTrue(element("home.featured.play").exists, "The featured card must exist")
        XCTAssertTrue(waitForAny(prefix: "home.row.", timeout: 10), "At least one Home row must appear")
    }

    /// The featured artwork starts at the screen's top edge, with no strip of background above it:
    /// the card on it starts below the artwork's 160 points of room for the sidebar's label.
    func testFeaturedArtworkStartsAtTopEdge() throws {
        let card = element("home.featured.play")
        guard card.waitForExistence(timeout: 20) else {
            try captureAndSkip("No featured videos — network unavailable or feed empty", in: app)
        }
        let atTop = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in card.frame.minY == 160 }, object: nil)
        XCTAssertEqual(
            XCTWaiter().wait(for: [atTop], timeout: 10), .completed,
            "The featured card starts at \(card.frame.minY), not 160: the artwork is off the top edge")
    }

    func testNoErrorStateOnHomeLoad() throws {
        XCTAssertTrue(element("home.feed").waitForExistence(timeout: 15), "home.feed must appear")
        guard element("home.featured.play").waitForExistence(timeout: 20) else {
            try captureAndSkip("No featured videos — network unavailable or feed empty", in: app)
        }
        XCTAssertFalse(
            app.staticTexts["Couldn't Load Your Feed"].exists,
            "The load-error state must not show when the feed loaded")
    }

    func testPickingHomeAgainReturnsToTopThenReloads() throws {
        XCTAssertTrue(element("home.feed").waitForExistence(timeout: 15), "home.feed must appear")
        guard element("home.featured.play").waitForExistence(timeout: 20) else {
            try captureAndSkip("No featured videos — network unavailable or feed empty", in: app)
        }

        waitForSidebarToClose(in: app)
        for _ in 0..<5 { press(.down, in: app) }
        XCTAssertFalse(app.focusedElement("home.featured.play").exists, "Down must leave the featured card")
        XCTAssertTrue(
            element("sidebar.pageLabel").waitForExistence(timeout: 5), "Scrolled down, Home must stay labelled")

        try openSection(.home, in: app)
        XCTAssertTrue(
            app.focusedElement("home.featured.play").waitForExistence(timeout: 5),
            "Picking Home again must go back to the featured card at the top")
        XCTAssertTrue(
            element("sidebar.pageLabel").waitForNonExistence(timeout: 5), "At the top the system's label is enough")

        try openSidebar(in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(element("home.refreshing").waitForExistence(timeout: 5), "Picking Home at the top must reload it")
    }

    func testLongPressRightAfterMovingToAnotherLineOpensMenu() throws {
        XCTAssertTrue(element("home.feed").waitForExistence(timeout: 15), "home.feed must appear")
        guard element("home.featured.play").waitForExistence(timeout: 20) else {
            try captureAndSkip("No featured videos — network unavailable or feed empty", in: app)
        }
        let focusedCard = app.descendants(matching: .any)
            .matching(NSPredicate(format: "hasFocus == true AND identifier BEGINSWITH 'video.card.'")).firstMatch
        waitForSidebarToClose(in: app)
        for _ in 0..<8 where !focusedCard.exists { press(.down, in: app) }
        guard focusedCard.exists else {
            try captureAndFail("Down from the featured video reached no video card", in: app)
        }

        let menuItem = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Play Next'")).firstMatch
        for line in 1...3 {
            // The list is still scrolling to the new line when the press starts.
            remote.press(.down)
            remote.press(.select, forDuration: 0.6)
            XCTAssertTrue(menuItem.waitForExistence(timeout: 3), "The menu must open on line \(line)")
            remote.press(.menu)
            XCTAssertTrue(menuItem.waitForNonExistence(timeout: 5), "Back must close the menu")
        }
    }
}
