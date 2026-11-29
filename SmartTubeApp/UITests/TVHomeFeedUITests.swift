#if os(tvOS)
import XCTest

// MARK: - TVHomeFeedUITests
//
// Verifies the tvOS Home tab: the featured videos and rows load, no error state on launch,
// and clicking the selected Home tab again returns to the top (and, at the top, reloads).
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
        app.launch()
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

    private func hasFocus(_ identifier: String) -> Bool {
        let pred = NSPredicate(format: "identifier == %@ AND hasFocus == true", identifier)
        return app.descendants(matching: .any).matching(pred).firstMatch.exists
    }

    /// Waits up to `timeout` seconds for at least one element whose identifier starts with `prefix`.
    private func waitForAny(prefix: String, timeout: TimeInterval = 20) -> Bool {
        let predicate = NSPredicate(format: "identifier BEGINSWITH %@", prefix)
        let matches = app.descendants(matching: .any).matching(predicate)
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count > 0"), object: matches)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    // MARK: - Tests

    /// Home must appear within 15 s of launch.
    func testHomeFeedLoadsWithinTimeout() throws {
        XCTAssertTrue(element("home.feed").waitForExistence(timeout: 15), "home.feed must appear within 15 s of launch")
    }

    /// At least one video card must appear once the feeds load.
    func testVideoCardsPopulateHomeFeed() throws {
        XCTAssertTrue(element("home.feed").waitForExistence(timeout: 15), "home.feed must appear")
        guard waitForAny(prefix: "video.card.") else {
            try captureAndSkip("No video cards within 20 s — network unavailable or feed empty", in: app)
        }
    }

    /// Signed in, the featured videos sit on top and the rows follow.
    func testFeaturedAndRowsAppear() throws {
        XCTAssertTrue(element("home.feed").waitForExistence(timeout: 15), "home.feed must appear")
        guard element("home.featured").waitForExistence(timeout: 20) else {
            try captureAndSkip("No featured videos — network unavailable or feed empty", in: app)
        }
        XCTAssertTrue(element("home.featured.play").exists, "The featured card must exist")
        XCTAssertTrue(waitForAny(prefix: "home.row.", timeout: 10), "At least one Home row must appear")
    }

    /// No error state on a normal launch.
    func testNoErrorStateOnHomeLoad() throws {
        XCTAssertTrue(element("home.feed").waitForExistence(timeout: 15), "home.feed must appear")
        guard waitForAny(prefix: "video.card.") else {
            try captureAndSkip("No video cards within 20 s — network unavailable or feed empty", in: app)
        }
        XCTAssertFalse(
            app.staticTexts["Couldn't Load Your Feed"].exists,
            "The load-error state must not show when the feed loaded")
    }

    /// Because You Watched is a grid: Down from its first line moves to its second line
    /// (focus stays inside the row) instead of leaving for the next row.
    func testBecauseYouWatchedIsAGrid() throws {
        XCTAssertTrue(element("home.feed").waitForExistence(timeout: 15), "home.feed must appear")
        guard waitForAny(prefix: "video.card.") else {
            try captureAndSkip("No video cards within 20 s — network unavailable or feed empty", in: app)
        }
        let focusedInGrid = NSPredicate(format: "identifier BEGINSWITH 'home.row.becauseYouWatched-'")
        func gridWithFocus() -> XCUIElement? {
            let grids = app.descendants(matching: .any).matching(focusedInGrid).allElementsBoundByIndex
            return grids.first {
                $0.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists
            }
        }

        // Down row by row (featured, Continue Watching, Subscriptions, …) into the first grid.
        var downs = 0
        while gridWithFocus() == nil, downs < 6 {
            remote.press(.down)
            Thread.sleep(forTimeInterval: 0.8)
            downs += 1
        }
        guard let grid = gridWithFocus() else {
            try captureAndSkip("No Because You Watched row reached after \(downs) ↓ (no watch history?)", in: app)
        }
        let gridID = grid.identifier
        let cards = grid.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'video.card.'"))
        guard cards.count > 4 else {
            try captureAndSkip("The Because You Watched row has one line only", in: app)
        }
        let firstFocused = cards.matching(NSPredicate(format: "hasFocus == true")).firstMatch.identifier

        remote.press(.down)
        Thread.sleep(forTimeInterval: 0.8)

        XCTAssertEqual(gridWithFocus()?.identifier, gridID, "↓ in the first grid line must stay in the grid")
        XCTAssertNotEqual(
            cards.matching(NSPredicate(format: "hasFocus == true")).firstMatch.identifier, firstFocused,
            "↓ must move to the second grid line")
    }

    /// Clicking the selected Home tab again scrolls back to the top: after moving into the
    /// rows and back up to the tab bar, Down lands on the featured card again.
    func testReselectingHomeTabReturnsToTop() throws {
        XCTAssertTrue(element("home.feed").waitForExistence(timeout: 15), "home.feed must appear")
        guard element("home.featured.play").waitForExistence(timeout: 20), waitForAny(prefix: "video.card.") else {
            try captureAndSkip("No featured videos or cards — network unavailable or feed empty", in: app)
        }

        // Into the rows, then up past the featured video to the tab bar.
        for _ in 0..<3 {
            remote.press(.down)
            Thread.sleep(forTimeInterval: 0.6)
        }
        for _ in 0..<4 {
            remote.press(.up)
            Thread.sleep(forTimeInterval: 0.6)
        }
        // Stop here if focus is still in the content: Select would play a video.
        XCTAssertFalse(
            app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true"))
                .matching(NSPredicate(format: "identifier BEGINSWITH 'home.' OR identifier BEGINSWITH 'video.card.'"))
                .firstMatch.exists,
            "Up from the featured card must reach the tab bar")
        // Select on the (selected) Home tab: at the top, it reloads.
        remote.press(.select)
        XCTAssertTrue(element("home.featured.play").waitForExistence(timeout: 20), "Home must reload")
        Thread.sleep(forTimeInterval: 1.5)
        if !hasFocus("home.featured.play") {
            remote.press(.down)
            Thread.sleep(forTimeInterval: 1.0)
        }
        XCTAssertTrue(
            hasFocus("home.featured.play"),
            "After re-selecting the Home tab, focus must be able to land on the featured card")
    }
}
#endif
