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

    /// Right out of the sidebar goes back to the card Left came from, also deep in the grid.
    func testRightFromSidebarReturnsToTheSameCard() throws {
        _ = try moveDownToFirstVideoCard()
        let card = app.focusedElement(prefix: "video.card.")
        for line in 1...4 {
            press(.down, in: app)
            XCTAssertTrue(card.waitForExistence(timeout: 5), "Down reached no card on line \(line)")
            var before = card.identifier
            while press(.left, in: app, timeout: 2), card.exists { before = card.identifier }
            XCTAssertNotNil(app.focusedSidebarSection, "Left did not open the sidebar")
            remote.press(.right)
            XCTAssertTrue(app.sidebarItem(.home).waitForNonExistence(timeout: 5), "Right did not close the sidebar")
            XCTAssertTrue(
                app.focusedElement(before).waitForExistence(timeout: 5), "Right led to another card on line \(line)")
        }
    }

    /// The account below the sections is part of the sidebar: Right from it also returns to the card.
    func testRightFromTheAccountReturnsToTheSameCard() throws {
        _ = try moveDownToFirstVideoCard()
        let card = app.focusedElement(prefix: "video.card.")
        press(.down, in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 5), "Down reached no card")
        var before = card.identifier
        while press(.left, in: app, timeout: 2), card.exists { before = card.identifier }
        XCTAssertNotNil(app.focusedSidebarSection, "Left did not open the sidebar")
        let account = app.focusedElement("sidebar.account")
        for _ in 0..<SidebarSection.allCases.count where !account.exists { press(.down, in: app, timeout: 1) }
        XCTAssertTrue(account.exists, "Down did not reach the account")
        remote.press(.right)
        XCTAssertTrue(app.sidebarItem(.home).waitForNonExistence(timeout: 5), "Right did not close the sidebar")
        XCTAssertTrue(app.focusedElement(before).waitForExistence(timeout: 5), "Right led to another card")
    }

    /// Add to Home asks where the new row goes; Back adds nothing.
    func testAddToHomeAsksForThePlace() throws {
        _ = try moveDownToFirstVideoCard()
        remote.press(.select, forDuration: 1)
        let openChannel = app.cells.containing(NSPredicate(format: "label == 'Open Channel'"))
            .matching(NSPredicate(format: "hasFocus == true")).firstMatch
        for _ in 0..<6 where !openChannel.waitForExistence(timeout: 1) { remote.press(.down) }
        remote.press(.select)
        let button = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'home.addToHomeButton'")).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20), "The channel page has no Add to Home")
        let focusedButton = app.focusedElement("home.addToHomeButton")
        for _ in 0..<12 where !focusedButton.exists { press(.right, in: app, timeout: 1) }
        guard focusedButton.exists else { try captureAndFail("Right did not reach Add to Home", in: app) }
        if button.label == "On Home" { remote.press(.select) }

        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'settings.homeRow.channel.'")).firstMatch
        let recommended = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'settings.homeRow.recommended'")).firstMatch
        remote.press(.select)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Add to Home did not show the rows")
        remote.press(.menu)
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "Back did not close the rows")
        XCTAssertEqual(button.label, "Add to Home", "Back added the channel")

        remote.press(.select)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Add to Home did not show the rows again")
        XCTAssertLessThan(row.frame.minY, recommended.frame.minY)
        remote.press(.down)
        let isLast = NSPredicate { _, _ in row.frame.minY > recommended.frame.minY }
        XCTAssertEqual(
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: isLast, object: nil)], timeout: 5), .completed,
            "Down did not move the new row")
        remote.press(.select)
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "Select did not close the rows")
        XCTAssertEqual(button.label, "On Home", "Select did not add the channel")
        remote.press(.select)
        XCTAssertTrue(
            app.buttons["Add to Home"].firstMatch.waitForExistence(timeout: 5), "Select did not take the channel off")
    }

    /// Add to Sidebar on a card asks where the video goes; Back adds nothing, and the menu then
    /// takes it off again.
    func testAddVideoToSidebarAsksForThePlace() throws {
        _ = try moveDownToFirstVideoCard()
        let videoId = app.focusedElement(prefix: "video.card.").identifier.replacingOccurrences(
            of: "video.card.", with: "")
        let entry = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", "settings.sidebarEntry.video.\(videoId)")).firstMatch
        try selectInCardMenu("Remove from Sidebar", ifPresent: true)

        try selectInCardMenu("Add to Sidebar")
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "Add to Sidebar did not show the entries")
        remote.press(.menu)
        XCTAssertTrue(entry.waitForNonExistence(timeout: 5), "Back did not close the entries")

        try selectInCardMenu("Add to Sidebar")
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "Back added the video")
        remote.press(.select)
        XCTAssertTrue(entry.waitForNonExistence(timeout: 5), "Select did not close the entries")
        try selectInCardMenu("Remove from Sidebar")
        try selectInCardMenu("Add to Sidebar")
        remote.press(.menu)
    }

    /// Opens the focused card's menu and selects `label`. With `ifPresent`, a menu without it is
    /// closed again.
    private func selectInCardMenu(_ label: String, ifPresent: Bool = false) throws {
        remote.press(.select, forDuration: 1)
        let item = app.cells.containing(NSPredicate(format: "label == %@", label))
            .matching(NSPredicate(format: "hasFocus == true")).firstMatch
        let anyItem = app.cells.containing(NSPredicate(format: "label == 'Play Next'")).firstMatch
        XCTAssertTrue(anyItem.waitForExistence(timeout: 5), "The card's menu did not open")
        for _ in 0..<12 where !item.waitForExistence(timeout: 1) { remote.press(.down) }
        guard item.exists else {
            if ifPresent {
                remote.press(.menu)
                XCTAssertTrue(anyItem.waitForNonExistence(timeout: 5), "Back did not close the menu")
                return
            }
            try captureAndFail("The card's menu has no \(label)", in: app)
        }
        remote.press(.select)
        XCTAssertTrue(anyItem.waitForNonExistence(timeout: 5), "\(label) did not close the menu")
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
