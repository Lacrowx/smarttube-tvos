import XCTest

// MARK: - TVNativePlayerUITests
//
// Apple's player (AVPlayerViewController), the only tvOS player. Opens dQw4w9WgXcQ directly (it
// plays signed out in the Simulator, as an HLS stream) and drives the transport bar with the
// remote. The app's menus sit next to Apple's Subtitles and Audio buttons.
//
// Run against the "SmartTube tvOS" tvOS scheme:
//   xcodebuild test -workspace SmartTube.xcworkspace -scheme "SmartTube tvOS"
//     -destination "platform=tvOS Simulator,name=Apple TV 4K (4th generation)"
//     -only-testing:SmartTubeTVUITests/TVNativePlayerUITests

final class TVNativePlayerUITests: XCTestCase {

    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--uitesting-deeplink-video=dQw4w9WgXcQ"]
        app.launchInEnglish()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: - Helpers

    private func cell(_ label: String) -> XCUIElement {
        app.cells.matching(labelPredicate(label)).firstMatch
    }

    /// The same, only while it has focus. AVKit lists each button and row twice in the
    /// accessibility tree, and only one copy reports focus.
    private func focusedCell(_ label: String) -> XCUIElement {
        app.cells.matching(
            NSCompoundPredicate(andPredicateWithSubpredicates: [
                labelPredicate(label), NSPredicate(format: "hasFocus == true"),
            ])
        ).firstMatch
    }

    private func labelPredicate(_ label: String) -> NSPredicate {
        NSPredicate(format: "label == %@ OR label ENDSWITH %@ OR label BEGINSWITH %@", label, ", \(label)", "\(label),")
    }

    private func press(_ button: XCUIRemote.Button, untilFocused label: String, limit: Int = 6) -> Bool {
        let target = focusedCell(label)
        for _ in 0..<limit {
            if target.exists { return true }
            remote.press(button)
            if target.waitForExistence(timeout: 1.5) { return true }
        }
        return target.exists
    }

    private var focusedMenuButton: XCUIElement {
        app.cells.matching(
            NSPredicate(
                format: "label IN %@ AND hasFocus == true", ["Quality", "Open on Phone", "More", "Subtitles", "Audio"])
        ).firstMatch
    }

    private func showMenuButtons() throws {
        let title = app.staticTexts["player.titleLabel"].firstMatch
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != ''"), object: title)
        guard XCTWaiter().wait(for: [loaded], timeout: 45) == .completed else {
            try captureAndSkip("The video did not load — network unavailable?", in: app)
        }
        // AVKit keeps the menu buttons in the accessibility tree while the bar is hidden, so
        // wait until one of them has focus.
        for _ in 0..<3 where !focusedMenuButton.exists {
            // Up, not Select: with the bar still up, Select can press Like, which changes a real account.
            remote.press(.up)
            _ = focusedMenuButton.waitForExistence(timeout: 3)
            // Signed in, Previous/Next Video sit left of the menus and can take the focus.
            for _ in 0..<4 where !focusedMenuButton.exists {
                remote.press(.right)
                _ = focusedMenuButton.waitForExistence(timeout: 1.5)
            }
        }
        guard focusedMenuButton.exists else {
            try captureAndFail("The transport bar's menu buttons did not take focus", in: app)
        }
    }

    private func openMenu(_ label: String) throws {
        let button = cell(label)
        guard button.exists, focusedMenuButton.exists else {
            captureState("no \(label) button", in: app)
            XCTFail("The transport bar has no focused menu button or no \(label) button")
            return
        }
        let direction: XCUIRemote.Button = button.frame.minX < focusedMenuButton.frame.minX ? .left : .right
        XCTAssertTrue(press(direction, untilFocused: label), "Focus did not reach \(label)")
        remote.press(.select)
    }

    // MARK: - Tests

    func testTransportBarHasTheAppMenus() throws {
        try showMenuButtons()
        XCTAssertTrue(cell("Quality").exists, "Quality menu button missing")
        XCTAssertTrue(cell("More").exists, "More menu button missing")
    }

    /// The button opens the QR code, and Back closes the code, not the player.
    func testOpenOnPhoneShowsTheCode() throws {
        try showMenuButtons()
        try openMenu("Open on Phone")
        let code = app.descendants(matching: .any).matching(identifier: "phone.code").firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 5), "Open on Phone showed no QR code")
        remote.press(.menu)
        XCTAssertTrue(code.waitForNonExistence(timeout: 5), "Back did not close the QR code")
        XCTAssertTrue(app.staticTexts["player.titleLabel"].firstMatch.exists, "Back closed the player")
    }

    /// The Quality menu lists the HLS stream's own heights (the response's formats have no URLs).
    func testQualityMenuListsTheStreamsHeights() throws {
        try showMenuButtons()
        try openMenu("Quality")
        XCTAssertTrue(cell("Auto").waitForExistence(timeout: 5), "Quality menu has no Auto row")
        for height in ["1080p", "720p", "360p"] {
            XCTAssertTrue(cell(height).exists, "Quality menu has no \(height) row")
        }
    }

    func testPickedQualityIsMarkedSelected() throws {
        try showMenuButtons()
        try openMenu("Quality")
        let row = cell("720p")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Quality menu has no 720p row")
        XCTAssertTrue(press(.down, untilFocused: "720p", limit: 8), "Focus did not reach the 720p row")
        remote.press(.select)
        _ = row.waitForNonExistence(timeout: 3)
        try showMenuButtons()
        try openMenu("Quality")
        let selected = app.cells.matching(
            NSPredicate(format: "label BEGINSWITH 'selected' AND label CONTAINS '720p'")
        ).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5), "720p is not marked selected")
    }

    func testGoToChannelOpensTheChannel() throws {
        try goToChannel()
    }

    private func goToChannel() throws {
        try showMenuButtons()
        try openMenu("More")
        let goToChannel = cell("Go to Channel")
        XCTAssertTrue(goToChannel.waitForExistence(timeout: 5), "More menu has no Go to Channel row")
        XCTAssertTrue(press(.down, untilFocused: "Go to Channel"), "Focus did not reach Go to Channel")
        remote.press(.select)
        let channel = app.descendants(matching: .any).matching(identifier: "channel.view").firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 15), "The channel page did not open")
    }

    /// The channel's buttons are on the filter chips' line and as high as they are, so Right leads
    /// from the chips to them.
    func testChannelButtonsAreInLineWithTheChips() throws {
        try goToChannel()
        let chip = app.buttons.matching(NSPredicate(format: "label == 'All' AND hasFocus == true")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "The page did not open on the All chip")
        let skipSponsors = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Skip Sponsors'")).firstMatch
        XCTAssertTrue(skipSponsors.waitForExistence(timeout: 5), "The page has no Skip Sponsors button")
        let shorts = app.buttons["Shorts"].firstMatch
        XCTAssertEqual(skipSponsors.frame.midY, shorts.frame.midY, accuracy: 1)
        XCTAssertEqual(skipSponsors.frame.height, shorts.frame.height, accuracy: 1)

        for _ in 0..<2 { press(.right, in: app) }
        XCTAssertTrue(skipSponsors.hasFocus, "Right did not reach Skip Sponsors")
        XCTAssertTrue(press(.right, in: app), "Right did not reach the button next to it")
        for _ in 0..<3 { press(.left, in: app) }
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "Left did not go back to the chips")
    }

    /// Opens the channel's Shorts from the filter chips. The chip must keep the focus: it used to
    /// jump to the first one.
    private func showChannelShorts() throws {
        try goToChannel()
        let chip = app.buttons.matching(NSPredicate(format: "label == 'Shorts' AND hasFocus == true")).firstMatch
        for _ in 0..<4 where !chip.exists {
            remote.press(.right)
            _ = chip.waitForExistence(timeout: 1.5)
        }
        guard chip.exists else { try captureAndFail("Focus did not reach the Shorts chip", in: app) }
        remote.press(.select)
        let chosen = app.buttons.matching(NSPredicate(format: "label == 'Shorts' AND isSelected == true")).firstMatch
        XCTAssertTrue(chosen.waitForExistence(timeout: 5), "Select did not choose Shorts")
        let video = app.scrollViews["channel.view"].descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'video.card.'")).firstMatch
        XCTAssertTrue(video.waitForNonExistence(timeout: 5), "Videos still show above the Shorts")
        assertStays(chip, for: 2, "The focus left the Shorts chip")
    }

    /// Up plays the next short and Down the previous one, whether the controls show or not.
    func testUpAndDownSwitchShortsOfAChannel() throws {
        try showChannelShorts()
        let short = app.focusedElement(prefix: "shorts.card.")
        for _ in 0..<3 where !short.exists {
            remote.press(.down)
            _ = short.waitForExistence(timeout: 1.5)
        }
        guard short.exists else { try captureAndSkip("The channel's home page has no Shorts", in: app) }
        remote.press(.select)

        let position = app.staticTexts["shorts.indexLabel"].firstMatch
        XCTAssertTrue(position.waitForExistence(timeout: 10), "The Shorts player did not open")
        let first = position.label
        remote.press(.up)
        waitForLabel(of: position, "!=", first, "Up did not play the next short")
        remote.press(.down)
        waitForLabel(of: position, "==", first, "Down did not go back to the short before")

        remote.press(.right)
        let controls = app.descendants(matching: .any).matching(identifier: "shorts.controlsOverlay").firstMatch
        XCTAssertTrue(controls.waitForExistence(timeout: 5), "Right did not show the controls")
        remote.press(.up)
        waitForLabel(of: position, "!=", first, "Up did not play the next short with the controls showing")

        remote.press(.menu)
        XCTAssertTrue(position.waitForNonExistence(timeout: 5), "Back did not close the Shorts player")
    }

    private func waitForLabel(of element: XCUIElement, _ comparison: String, _ label: String, _ message: String) {
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label \(comparison) %@", label), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 10), .completed, message)
    }

    /// Turns Stats for Nerds on from the More menu; the transport bar still shows afterwards.
    private func showStatsForNerds() throws -> XCUIElement {
        try showMenuButtons()
        try openMenu("More")
        XCTAssertTrue(cell("Stats for Nerds").waitForExistence(timeout: 5), "More menu has no Stats for Nerds row")
        XCTAssertTrue(press(.down, untilFocused: "Stats for Nerds", limit: 8), "Focus did not reach Stats for Nerds")
        remote.press(.select)
        let stats = app.descendants(matching: .any).matching(identifier: "player.statsForNerds").firstMatch
        XCTAssertTrue(stats.waitForExistence(timeout: 5), "Stats for Nerds did not show")
        return stats
    }

    /// Back hides Stats for Nerds and leaves the video playing; the next Back closes the player.
    func testBackHidesStatsForNerdsBeforeClosingThePlayer() throws {
        let stats = try showStatsForNerds()
        XCTAssertTrue(focusedMenuButton.waitForNonExistence(timeout: 20), "The transport bar did not hide")

        remote.press(.menu)
        XCTAssertTrue(stats.waitForNonExistence(timeout: 5), "Back did not hide Stats for Nerds")
        let title = app.staticTexts["player.titleLabel"].firstMatch
        XCTAssertTrue(title.exists, "Back closed the player instead of hiding Stats for Nerds")

        remote.press(.menu)
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "The second Back did not close the player")
    }

    /// With the controls showing, Back hides Stats for Nerds first and leaves the controls up.
    func testBackHidesStatsForNerdsBeforeTheControls() throws {
        let stats = try showStatsForNerds()
        XCTAssertTrue(focusedMenuButton.waitForExistence(timeout: 5), "The transport bar is not showing")

        remote.press(.menu)
        XCTAssertTrue(stats.waitForNonExistence(timeout: 5), "Back did not hide Stats for Nerds")
        XCTAssertTrue(focusedMenuButton.exists, "Back hid the controls instead of Stats for Nerds")
    }
}

// MARK: - TVEndScreenUITests
//
// The creator's end cards in their corner bubble. `--uitesting-seek-to-end-screen` jumps to just
// before the end screen; dQw4w9WgXcQ has two video cards and a playlist card there.

final class TVEndScreenUITests: XCTestCase {

    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "--uitesting-deeplink-video=dQw4w9WgXcQ", "--uitesting-seek-to-end-screen",
            "--uitesting-disable-sponsorblock",
        ]
    }

    override func tearDownWithError() throws {
        app = nil
    }

    private var cards: XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'player.endCard.'"))
    }

    /// Launches the app and returns the end-screen bubble. Skips when the video doesn't play or
    /// its end cards don't load, which the network can explain; the app posts both signals.
    private func endScreen() throws -> XCUIElement {
        let playing = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.player.ready")
        let cardsLoaded = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.endcards.ready")
        app.launchInEnglish()
        guard XCTWaiter().wait(for: [playing], timeout: 45) == .completed else {
            try captureAndSkip("The video did not play — network unavailable?", in: app)
        }
        guard XCTWaiter().wait(for: [cardsLoaded], timeout: 30) == .completed else {
            try captureAndSkip("The video's end cards did not load — network unavailable?", in: app)
        }
        let bubble = app.descendants(matching: .any).matching(identifier: "player.endScreen").firstMatch
        guard bubble.waitForExistence(timeout: 90) else {
            try captureAndFail("The video loaded, but its end screen did not show", in: app)
        }
        return bubble
    }

    /// Right highlights the first card without opening the transport bar, and Select plays it.
    func testRemoteChoosesAnEndCard() throws {
        let bubble = try endScreen()
        XCTAssertGreaterThanOrEqual(cards.count, 2, "The bubble has too few cards")
        let title = app.staticTexts["player.titleLabel"].firstMatch
        let firstTitle = title.label

        remote.press(.right)
        let first = cards.element(boundBy: 0)
        let highlighted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: first)
        XCTAssertEqual(XCTWaiter().wait(for: [highlighted], timeout: 5), .completed, "Right did not highlight a card")
        XCTAssertFalse(cards.element(boundBy: 1).isSelected, "More than one card is highlighted")

        remote.press(.select)
        XCTAssertTrue(bubble.waitForNonExistence(timeout: 10), "The bubble stayed after choosing a card")
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != '' AND label != %@", firstTitle), object: title)
        XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 30), .completed, "The card's video did not play")
    }

    /// Down highlights the first card, and the next Down lets go of it again.
    func testDownEntersAndLeavesTheEndCards() throws {
        _ = try endScreen()
        let first = cards.element(boundBy: 0)

        remote.press(.down)
        let highlighted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: first)
        XCTAssertEqual(XCTWaiter().wait(for: [highlighted], timeout: 5), .completed, "Down did not highlight a card")

        remote.press(.down)
        let released = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == false"), object: first)
        XCTAssertEqual(XCTWaiter().wait(for: [released], timeout: 5), .completed, "Down did not let go of the card")
    }
}
