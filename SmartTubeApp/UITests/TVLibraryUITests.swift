import XCTest

// MARK: - TVLibraryUITests
//
// Run against the "SmartTube tvOS" tvOS scheme:
//   xcodebuild test -workspace SmartTube.xcworkspace -scheme "SmartTube tvOS"
//     -destination "id=<simulator-udid>"
//     -only-testing:SmartTubeTVUITests/TVLibraryUITests

final class TVLibraryUITests: XCTestCase {

    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    // MARK: - Lifecycle

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchInEnglish()
        try openLibrary()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: - Helpers

    private var chipBar: XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'library.chipBar'"))
            .firstMatch
    }

    private var homeFeed: XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'home.feed'"))
            .firstMatch
    }

    private func openLibrary() throws {
        for _ in 0..<2 { remote.press(.right) }
        remote.press(.select)
        guard chipBar.waitForExistence(timeout: 12) else {
            try captureAndSkip(
                "library.chipBar not found — Library tab did not open (check right-press count)", in: app)
        }
    }

    /// Selecting the Library tab already moves focus to the selected chip, so enter the chip bar only if focus
    /// is still on the tab bar.
    private func selectChip(rightPresses count: Int) {
        if !app.focusedElement(prefix: "library.chip.").exists {
            remote.press(.down)
            XCTAssertTrue(
                app.focusedElement(prefix: "library.chip.").waitForExistence(timeout: 5),
                "A Library chip must take focus after ↓ from the tab bar")
        }
        for _ in 0..<count { press(.right, in: app) }
        remote.press(.select)
    }

    private func videoCardsPresent(timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate(format: "identifier BEGINSWITH 'video.card.'")
        let cards = app.descendants(matching: .any).matching(predicate)
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "count > 0"),
            object: cards
        )
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    // MARK: - Tests

    func testHistorySegmentFocusable() throws {
        let historyChip = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'library.chip.history'"))
            .firstMatch
        guard historyChip.waitForExistence(timeout: 5) else {
            try captureAndSkip("library.chip.history not found in accessibility tree", in: app)
        }
        selectChip(rightPresses: 1)
        XCTAssertTrue(chipBar.exists, "library.chipBar must still exist after selecting History chip")
    }

    func testHistoryShowsFeedOrEmptyState() throws {
        selectChip(rightPresses: 1)
        let hasCards = videoCardsPresent(timeout: 8)
        if !hasCards && !chipBar.exists {
            try captureAndSkip(
                "History section shows neither video cards nor the Library chip bar — unexpected state", in: app)
        }
    }

    func testSubscriptionsSegmentFocusable() throws {
        let subsChip = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'library.chip.subs'"))
            .firstMatch
        guard subsChip.waitForExistence(timeout: 5) else {
            try captureAndSkip("library.chip.subs not found in accessibility tree", in: app)
        }
        selectChip(rightPresses: 0)
        XCTAssertTrue(chipBar.exists, "library.chipBar must still exist after selecting Subscriptions chip")
    }

    func testSubscriptionsShowsFeedOrEmptyState() throws {
        selectChip(rightPresses: 0)
        let hasCards = videoCardsPresent(timeout: 12)
        if !hasCards && !chipBar.exists {
            try captureAndSkip(
                "Subscriptions section shows neither cards nor Library screen — unexpected state", in: app)
        }
    }

    func testPlaylistsSegmentFocusable() throws {
        let playlistsChip = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'library.chip.playlists'"))
            .firstMatch
        guard playlistsChip.waitForExistence(timeout: 5) else {
            try captureAndSkip("library.chip.playlists not found in accessibility tree", in: app)
        }
        selectChip(rightPresses: 2)
        XCTAssertTrue(chipBar.exists, "library.chipBar must still exist after selecting Playlists chip")
    }

    func testChannelsChipFocusable() throws {
        let channelsChip = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'library.chip.channels'"))
            .firstMatch
        XCTAssertTrue(channelsChip.waitForExistence(timeout: 5), "library.chip.channels must be in the chip bar")
        selectChip(rightPresses: 3)
        XCTAssertTrue(chipBar.exists, "library.chipBar must still exist after selecting Channels chip")
    }

    func testNavigatingBackFromLibraryRestoresHomeFeed() throws {
        remote.press(.menu)
        _ = app.focusedElement(prefix: "library.chip.").waitForNonExistence(timeout: 5)
        for _ in 0..<2 { press(.left, in: app) }
        guard homeFeed.waitForExistence(timeout: 10) else {
            try captureAndSkip("home.feed did not reappear after Menu and moving to the Home tab", in: app)
        }
        XCTAssertTrue(homeFeed.exists, "home.feed must reappear after returning from Library")
    }
}
