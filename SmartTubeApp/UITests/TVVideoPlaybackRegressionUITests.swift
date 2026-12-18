import XCTest

final class TVVideoPlaybackRegressionUITests: XCTestCase {

    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    // MARK: - Lifecycle

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launchInEnglish()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: - Helpers

    private func element(identifier: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", identifier))
            .firstMatch
    }

    private var titleLabel: XCUIElement {
        app.staticTexts["player.titleLabel"].firstMatch
    }

    private var homeFeed: XCUIElement {
        element(identifier: "home.feed")
    }

    /// Home's video rows are lazy: below the screen they have no cards until Home scrolls, so
    /// what shows that the feed loaded is the featured video or any card.
    private func waitForHomeContent(timeout: TimeInterval = 20) -> Bool {
        let predicate = NSPredicate(
            format:
                "identifier == 'home.featured' OR identifier BEGINSWITH 'video.card.' OR identifier BEGINSWITH 'shorts.card.'"
        )
        let cards = app.descendants(matching: .any).matching(predicate)
        let exp = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "count > 0"),
            object: cards)
        return XCTWaiter().wait(for: [exp], timeout: timeout) == .completed
    }

    /// Navigates from Home into the player on a regular video. Skips the test if Home content doesn't load
    /// (network unavailable).
    private func waitForPlayer(timeout: TimeInterval = 20) throws {
        guard homeFeed.waitForExistence(timeout: 15) else {
            try captureAndFail("home.feed did not appear — app failed to launch", in: app)
        }
        guard waitForHomeContent(timeout: 20) else {
            try captureAndSkip("Home showed nothing — network unavailable or feed empty", in: app)
        }
        guard focusVideoCard(in: app) != nil else {
            try captureAndFail("Home loaded, but moving down never focused a video card", in: app)
        }
        remote.press(.select)
        guard titleLabel.waitForExistence(timeout: timeout) else {
            try captureAndFail(
                "player.titleLabel did not appear within \(Int(timeout)) s — " + "player failed to open from Home",
                in: app
            )
        }
    }

    // MARK: - Tests

    /// The player opens from Home and stays open (a load failure would close it).
    func testPlayerOpensWithoutErrorBanner() throws {
        try waitForPlayer()

        assertStays(titleLabel, for: 3, "player.titleLabel must still be present 3 s after the player opened")
    }

    func testPlayerDoesNotCrashAfterMenuDismiss() throws {
        try waitForPlayer()

        remote.press(.menu)

        XCTAssertTrue(titleLabel.waitForNonExistence(timeout: 8), "Menu must close the player")
        XCTAssertTrue(
            homeFeed.waitForExistence(timeout: 8),
            "home.feed must reappear after pressing Menu in the player — "
                + "app may have crashed or become unresponsive"
        )
    }

    func testSecondVideoPlaysAfterFirst() throws {
        try waitForPlayer()

        remote.press(.menu)

        guard titleLabel.waitForNonExistence(timeout: 8), homeFeed.waitForExistence(timeout: 8) else {
            try captureAndFail("home.feed did not reappear after dismissing first player", in: app)
        }

        press(.right, in: app)
        guard focusVideoCard(in: app) != nil else {
            try captureAndFail("No video card took focus after the first player closed", in: app)
        }
        remote.press(.select)

        guard titleLabel.waitForExistence(timeout: 15) else {
            try captureAndFail(
                "Second player did not open within 15 s — player may be in a ghost/stuck state", in: app)
        }
    }

    /// A persistent spinner means the playback pipeline is stalled.
    func testNoLoadingSpinnerAfterPlaybackStarts() throws {
        try waitForPlayer()

        let spinners = app.activityIndicators
        let noSpinner = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 0"), object: spinners)
        XCTAssertEqual(
            XCTWaiter().wait(for: [noSpinner], timeout: 8), .completed,
            "Expected 0 activity indicators 8 s after player opened, "
                + "found \(spinners.count) — loading spinner may be permanently stuck")
    }

    /// The controls overlay auto-hides after about 4 s; the player must outlive it.
    func testPlaybackContinuesAfterControlsHide() throws {
        try waitForPlayer()

        assertStays(
            titleLabel, for: 5,
            "player.titleLabel must still exist after controls auto-hide — "
                + "player may have been dismissed or crashed when controls faded out")
    }
}
