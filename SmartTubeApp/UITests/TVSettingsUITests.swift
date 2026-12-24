import XCTest

// MARK: - TVSettingsUITests
//
// No network access is required — all tested elements are static UI.
//
// Navigation: sidebar → Settings → select (focus lands on the first category);
// down × n → select opens category n.

final class TVSettingsUITests: XCTestCase {

    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    /// The categories in the order Settings lists them.
    private enum Category: Int {
        case account, feeds, player, sponsorBlock, interface, phone, playbackCheck, about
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
        try openSection(.settings, in: app)
        // The first category is the sentinel that Settings has rendered.
        guard element("settings.category.account").waitForExistence(timeout: 12) else {
            try captureAndFail("settings.category.account not found — Settings did not open", in: app)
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
        if !signInButton.waitForExistence(timeout: 5), element("settings.signOutButton").exists {
            try captureAndSkip("Signed in — this test needs a signed-out simulator", in: app)
        }
        XCTAssertTrue(signInButton.exists, "settings.signInButton must be in the accessibility tree when signed out")
    }

    func testFeedsShowsHideShorts() {
        open(.feeds)
        XCTAssertTrue(
            element("settings.hideShortsToggle").waitForExistence(timeout: 10),
            "settings.hideShortsToggle must be on the Feeds page")
    }

    func testInterfaceHoldsHomeLayoutSidebarAndCardSize() {
        open(.interface)
        for row in ["settings.homeLayoutLink", "settings.topShelfLink", "settings.sidebarLink", "settings.cardSize"] {
            XCTAssertTrue(element(row).waitForExistence(timeout: 10), "\(row) must be on the Interface page")
        }
    }

    /// Select picks a row up: Down takes it one row further and focus goes along, at the list's end it
    /// stays, and after Select the arrows move focus again.
    func testHomeLayoutRowFollowsTheRemote() throws {
        try openHomeLayout()
        let first = "settings.homeRow.continueWatching"
        let second = "settings.homeRow.subscriptions"
        try focusRow(first)
        XCTAssertLessThan(element(first).frame.minY, element(second).frame.minY, "Continue Watching starts on top")

        try pickUp(first)
        remote.press(.down)
        XCTAssertTrue(waitUntil(second, isAbove: first), "Down did not move the row")
        XCTAssertTrue(focusedRow(first).waitForExistence(timeout: 3), "Focus left the moving row")
        remote.press(.up)
        XCTAssertTrue(waitUntil(first, isAbove: second), "Up did not move the row back")
        remote.press(.up)
        assertStays(focusedRow(first), for: 2, "Focus left the moving row at the top of the list")

        remote.press(.select)
        XCTAssertTrue(press(.down, in: app), "Focus does not move after Select put the row down")
        XCTAssertTrue(focusedRow(second).exists, "Down must move focus, not the row")
        XCTAssertTrue(waitUntil(first, isAbove: second), "The row moved after Select put it down")
    }

    /// Back puts a moving row down and stays on the page.
    func testBackPutsHomeLayoutRowDown() throws {
        try openHomeLayout()
        let row = "settings.homeRow.continueWatching"
        try focusRow(row)
        try pickUp(row)
        remote.press(.menu)
        assertStays(focusedRow(row), for: 2, "Back left the page")
        XCTAssertTrue(press(.down, in: app), "The row still follows the remote after Back")
    }

    func testHomeLayoutTurnsRowOffAndOn() throws {
        try openHomeLayout()
        let row = "settings.homeRow.shorts"
        try focusRow(row)
        for state in ["Off", "On"] {
            remote.press(.select, forDuration: 1)
            let changed = element(row).staticTexts[state].firstMatch
            let isShown = changed.waitForExistence(timeout: 5) || element(row).label.hasSuffix(state)
            XCTAssertTrue(isShown, "A long press left the row at \(element(row).label)")
            XCTAssertTrue(focusedRow(row).waitForExistence(timeout: 5), "The long press moved focus")
            XCTAssertFalse(element(row).label.contains("Move"), "The long press picked the row up")
        }
    }

    /// One Mixed Row has a picker per spot in place of the rows' switches.
    func testTopShelfSwitchesToOneMixedRow() throws {
        open(.interface)
        try focusRow("settings.topShelfLink")
        remote.press(.select)
        let row = element("settings.topShelfRow.continueWatching")
        let spot = element("settings.topShelfSpot.1")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The rows have no switches")
        try focusRow("settings.topShelfMixed")

        remote.press(.select, forDuration: 0.3)
        XCTAssertTrue(spot.waitForExistence(timeout: 5), "The mixed row has no choice of its videos")
        XCTAssertTrue(spot.label.contains("Continue Watching"), "The second video is \(spot.label)")
        XCTAssertFalse(row.exists, "The mixed row still has the rows' switches")

        remote.press(.select, forDuration: 0.3)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The switches did not come back")
    }

    func testHomeLayoutLookOptionsChange() throws {
        try openHomeLayout()
        let featured = element("settings.showFeatured")
        let before = featured.value as? String
        for isChanged in [true, false] {
            remote.press(.select, forDuration: 0.3)
            let predicate = NSPredicate { _, _ in (featured.value as? String != before) == isChanged }
            let change = XCTNSPredicateExpectation(predicate: predicate, object: nil)
            XCTAssertEqual(XCTWaiter().wait(for: [change], timeout: 5), .completed, "Select did not switch Featured")
        }

        for (picker, option, direction) in [
            ("settings.homeSeeAllPosition", "Start of Row", XCUIRemote.Button.down),
            ("settings.homeGridColumns", "6", .down),
            // As they were, for the other tests.
            ("settings.homeGridColumns", "4", .up), ("settings.homeSeeAllPosition", "End of Row", .up),
        ] {
            try change(picker, to: option, with: direction)
        }
    }

    func testInterfaceOptionsChange() throws {
        open(.interface)
        XCTAssertTrue(element("settings.themeRow").waitForExistence(timeout: 10), "No Interface page")
        for (picker, option, direction) in [
            ("settings.themeRow", "Light", XCUIRemote.Button.down), ("settings.accentColorPicker", "Red", .down),
            ("settings.cardSize", "Large", .down),
            // As they were, for the other tests.
            ("settings.cardSize", "Medium", .up), ("settings.accentColorPicker", "Default", .up),
            ("settings.themeRow", "System", .up),
        ] {
            try change(picker, to: option, with: direction)
        }
    }

    func testAddsTopicToHomeAndRemovesIt() throws {
        try openHomeLayout()
        try focusRow("settings.addHomeTopic")
        remote.press(.select)
        XCTAssertTrue(element("settings.homeTopicField").waitForExistence(timeout: 10), "The topic page did not open")

        // The keyboard starts on "a".
        remote.press(.select)
        let done = app.buttons["done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "The keyboard did not open")
        remote.press(.select)
        for _ in 0..<5 where !done.hasFocus { press(.down, in: app, timeout: 2) }
        remote.press(.select)
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "The keyboard stayed open")
        try focusRow("settings.homeTopicAdd")
        remote.press(.select)

        XCTAssertTrue(
            element("settings.homeRow.topic.newest.a").waitForExistence(timeout: 10),
            "The topic is not among Home's rows")

        try focusRow("settings.editHomeRow.topic.newest.a")
        remote.press(.select)
        try change("settings.homeTopicPeriod", to: "This week", with: .down)
        try focusRow("settings.homeRowSave")
        remote.press(.select)
        let row = "settings.homeRow.topic.newest-week.a"
        XCTAssertTrue(element(row).waitForExistence(timeout: 10), "The topic's period did not change")

        try focusRow("settings.addHomeTopic")
        remote.press(.select)
        XCTAssertTrue(element("settings.homeTopicField").waitForExistence(timeout: 10), "The topic page did not open")
        try focusRow(row)
        remote.press(.select)
        XCTAssertTrue(element(row).waitForNonExistence(timeout: 5), "Select did not remove the topic")
    }

    /// In a form the cell around a row has focus, not the row with the identifier.
    private func focusedRow(_ identifier: String) -> XCUIElement {
        app.cells.matching(NSPredicate(format: "hasFocus == true"))
            .containing(NSPredicate(format: "identifier == %@", identifier))
            .firstMatch
    }

    private func openHomeLayout() throws {
        open(.interface)
        guard focusedRow("settings.homeLayoutLink").waitForExistence(timeout: 10) else {
            try captureAndFail("Home Layout does not have focus on the Interface page", in: app)
        }
        remote.press(.select)
        guard element("settings.showFeatured").waitForExistence(timeout: 10) else {
            try captureAndFail("The Home Layout page did not open", in: app)
        }
    }

    private func focusRow(_ identifier: String, with button: XCUIRemote.Button = .down) throws {
        for _ in 0..<15 where !focusedRow(identifier).exists { press(button, in: app, timeout: 2) }
        guard focusedRow(identifier).exists else {
            try captureAndFail("The remote did not reach \(identifier)", in: app)
        }
    }

    /// Opens `picker`, chooses `option` and checks that the picker's row shows it.
    private func change(_ picker: String, to option: String, with direction: XCUIRemote.Button) throws {
        try focusRow(picker, with: direction)
        remote.press(.select)
        let choice = app.cells.containing(NSPredicate(format: "label == %@", option)).firstMatch
        guard choice.waitForExistence(timeout: 5) else {
            try captureAndFail("\(picker) did not open its options", in: app)
        }
        try choose(option)
        let page = element(picker)
        XCTAssertTrue(page.waitForExistence(timeout: 5), "Choosing \(option) did not return to the page")
        let chosen = app.cells.containing(NSPredicate(format: "label CONTAINS %@", option)).firstMatch
        XCTAssertTrue(chosen.exists, "\(picker) does not show \(option)")
    }

    /// Picks `option` on a picker's page, where the current one has focus.
    private func choose(_ option: String) throws {
        let focused = app.cells.matching(NSPredicate(format: "hasFocus == true"))
            .containing(NSPredicate(format: "label == %@", option)).firstMatch
        for button in [XCUIRemote.Button.down, .down, .down, .up, .up, .up, .up] where !focused.exists {
            press(button, in: app, timeout: 1)
        }
        guard focused.exists else { try captureAndFail("The remote did not reach \(option)", in: app) }
        remote.press(.select)
    }

    private func pickUp(_ identifier: String) throws {
        remote.press(.select)
        let isPickedUp = element(identifier).staticTexts["Move"]
        guard isPickedUp.waitForExistence(timeout: 5) || element(identifier).label.contains("Move") else {
            try captureAndFail("Select did not pick \(identifier) up", in: app)
        }
    }

    private func waitUntil(_ upper: String, isAbove lower: String) -> Bool {
        let isAbove = NSPredicate { [self] _, _ in element(upper).frame.minY < element(lower).frame.minY }
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: isAbove, object: nil)], timeout: 5)
            == .completed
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

    func testPlayerPickerOpensItsOptions() throws {
        open(.player)
        XCTAssertTrue(element("settings.preferredQualityPicker").waitForExistence(timeout: 10), "No Player page")
        try focusRow("settings.preferredQualityPicker")
        remote.press(.select)
        XCTAssertTrue(
            element("settings.preferredQualityPicker").waitForNonExistence(timeout: 5),
            "The quality picker did not open its options")
    }

    func testPlaybackSpeedShowsBothDecimals() throws {
        open(.player)
        XCTAssertTrue(element("settings.preferredQualityPicker").waitForExistence(timeout: 10), "No Player page")
        try change("settings.playbackSpeed", to: "1.25×", with: .down)
        // As it was, for the other tests.
        try change("settings.playbackSpeed", to: "Normal", with: .up)
    }

    /// The phone page is off at first; its QR code comes and goes with it.
    func testPhonePageShowsItsCode() {
        open(.phone)
        // The page's header is one element for VoiceOver, with the code in it.
        let code = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'settings.pageHeader' AND label CONTAINS 'QR Code'")
        ).firstMatch
        XCTAssertTrue(element("settings.phonePage").waitForExistence(timeout: 10), "The Phone page must open")
        XCTAssertFalse(code.exists, "The phone page must be off until it is switched on")
        remote.press(.select)
        XCTAssertTrue(code.waitForExistence(timeout: 10), "Switched on, the Phone page shows no QR code")
        remote.press(.select)
        XCTAssertTrue(code.waitForNonExistence(timeout: 5), "Switched off, the Phone page still shows a QR code")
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

    /// With a page open and focus in the sidebar, Back closes the page and stays in the app.
    func testBackInSidebarClosesTheOpenPage() throws {
        open(.player)
        let playerRow = element("settings.preferredQualityPicker")
        XCTAssertTrue(playerRow.waitForExistence(timeout: 10), "The Player page did not open")

        try openSidebar(in: app)
        remote.press(.menu)

        XCTAssertTrue(
            element("settings.category.account").waitForExistence(timeout: 10),
            "Back must return to the list of categories")
        XCTAssertFalse(playerRow.exists, "Back must close the Player page")
        XCTAssertEqual(app.state, .runningForeground, "Back must not leave the app")
    }

    func testBackLeavesEmptyChannelSettings() throws {
        open(.player)
        try backReturns(from: "No Channel Settings", to: "settings.channelSettingsLink")
    }

    func testBackLeavesEmptyBlockedChannels() throws {
        open(.feeds)
        try backReturns(from: "No Blocked Channels", to: "settings.blockedChannels")
    }

    func testBackLeavesPlaylistsWhenSignedOut() throws {
        try openHomeLayout()
        try backReturns(from: "Sign in to see your playlists", to: "settings.addHomePlaylist")
    }

    /// Opens `link`, whose page is empty. With nothing on it that takes focus, Back would leave the app.
    private func backReturns(from emptyTitle: String, to link: String) throws {
        try focusRow(link)
        remote.press(.select)
        let empty = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", emptyTitle)).firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 10), "The page does not say \(emptyTitle)")

        remote.press(.menu)
        XCTAssertTrue(focusedRow(link).waitForExistence(timeout: 10), "Back did not return to \(link)")
        XCTAssertEqual(app.state, .runningForeground, "Back must not leave the app")
    }

    /// Regression test for #149: Settings must open on the first select press.
    /// Before the fix, MainTVTabView used an unbound TabView which made the tvOS focus
    /// engine require two presses — the first focused the tab, the second activated it.
    func testSettingsTabOpensSingleSelectPress() throws {
        // setUpWithError already opened Settings with one select, so reaching the sentinel is the check.
        XCTAssertTrue(
            element("settings.category.account").waitForExistence(timeout: 10),
            "#149 regression: Settings must open after a single select press, not two"
        )
    }
}
