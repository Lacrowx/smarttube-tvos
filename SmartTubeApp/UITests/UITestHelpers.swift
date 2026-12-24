import XCTest

// MARK: - UITestHelpers

// MARK: - Launch

extension XCUIApplication {
    /// Launches in English whatever the simulator's language: the tests find elements by their
    /// English labels.
    func launchInEnglish() {
        launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launch()
    }
}

// MARK: - XCTestCase diagnostic helpers

/// Ends a test after `captureAndFail` recorded its failure.
struct UITestFailure: Error {}

extension XCTestCase {

    /// The `throws -> Never` signature lets Swift treat every call site as a
    /// guaranteed scope-exit, so no trailing `return` is needed in guard-else blocks:
    ///
    ///     guard card.exists else {
    ///         try captureAndSkip("Feed empty — network issue", in: app)
    ///     }
    func captureAndSkip(
        _ reason: String,
        in app: XCUIApplication,
        file: StaticString = #file,
        line: UInt = #line
    ) throws -> Never {
        if app.state != .notRunning {
            let shot = app.screenshot()
            let shotAttachment = XCTAttachment(screenshot: shot)
            shotAttachment.name = "Skip state: \(reason.prefix(60))"
            shotAttachment.lifetime = .keepAlways
            add(shotAttachment)

            let treeAttachment = XCTAttachment(string: app.debugDescription)
            treeAttachment.name = "Accessibility tree at skip"
            treeAttachment.lifetime = .keepAlways
            add(treeAttachment)
        }

        throw XCTSkip(reason, file: file, line: line)
    }

    /// Like `captureAndSkip`, for a state the app reaches whatever the network or account: not
    /// reaching it is a bug, so the test fails.
    func captureAndFail(
        _ reason: String,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> Never {
        captureState(String(reason.prefix(60)), in: app)
        XCTFail(reason, file: file, line: line)
        throw UITestFailure()
    }

    /// Call just before an assertion that may fail, so the result bundle has visual context.
    func captureState(_ label: String = "failure", in app: XCUIApplication) {
        guard app.state != .notRunning else { return }
        let shot = app.screenshot()
        let shotAttachment = XCTAttachment(screenshot: shot)
        shotAttachment.name = "Screenshot: \(label)"
        shotAttachment.lifetime = .keepAlways
        add(shotAttachment)

        let treeAttachment = XCTAttachment(string: app.debugDescription)
        treeAttachment.name = "Accessibility tree: \(label)"
        treeAttachment.lifetime = .keepAlways
        add(treeAttachment)
    }
}

// MARK: - Focus and timing

/// The sidebar's entries in order, by their English labels.
enum SidebarSection: String, CaseIterable {
    case home = "Home"
    case search = "Search"
    case subscriptions = "Subscriptions"
    case history = "History"
    case playlists = "Playlists"
    case channels = "Channels"
    case live = "Live"
    case settings = "Settings"
}

extension XCUIApplication {
    /// The sidebar's entry for `section` while it has focus. The focused cell has no label of its
    /// own; the button in it does.
    func sidebarItem(_ section: SidebarSection) -> XCUIElement {
        cells.matching(NSPredicate(format: "hasFocus == true"))
            .containing(
                NSPredicate(
                    format: "elementType == %d AND label == %@", XCUIElement.ElementType.button.rawValue,
                    section.rawValue)
            )
            .firstMatch
    }

    var focusedSidebarSection: SidebarSection? {
        SidebarSection.allCases.first { sidebarItem($0).exists }
    }

    func focusedElement(_ identifier: String) -> XCUIElement {
        descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND hasFocus == true", identifier))
            .firstMatch
    }

    func focusedElement(prefix: String) -> XCUIElement {
        descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", prefix))
            .firstMatch
    }
}

extension XCTestCase {
    /// Presses `button` and waits until focus has moved off the element focused before, so the
    /// next step starts from where the press led. Returns false if focus stayed put for
    /// `timeout` seconds (the press hit the end of a row or list).
    @discardableResult
    func press(_ button: XCUIRemote.Button, in app: XCUIApplication, timeout: TimeInterval = 5) -> Bool {
        let before = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        let identifier = before.exists ? before.identifier : ""
        let label = before.exists ? before.label : ""
        XCUIRemote.shared.press(button)
        let moved = NSPredicate(
            format: "hasFocus == true AND NOT (identifier == %@ AND label == %@)", identifier, label)
        return app.descendants(matching: .any).matching(moved).firstMatch.waitForExistence(timeout: timeout)
    }

    /// The app starts with the sidebar open; tvOS closes it after a few seconds without a press.
    func waitForSidebarToClose(in app: XCUIApplication) {
        XCTAssertTrue(app.sidebarItem(.home).waitForNonExistence(timeout: 15), "The sidebar stayed open after launch")
    }

    /// Opens the sidebar and picks `section`.
    func openSection(_ section: SidebarSection, in app: XCUIApplication) throws {
        try openSidebar(in: app)
        let order = SidebarSection.allCases
        guard let start = app.focusedSidebarSection, let from = order.firstIndex(of: start),
            let to = order.firstIndex(of: section)
        else {
            try captureAndFail("The sidebar opened without focus on a section", in: app)
        }
        for next in from < to ? Array(order[from...to].dropFirst()) : order[to...from].dropLast().reversed() {
            XCUIRemote.shared.press(from < to ? .down : .up)
            guard app.sidebarItem(next).waitForExistence(timeout: 5) else {
                try captureAndFail("Focus did not reach \(next.rawValue) in the sidebar", in: app)
            }
        }
        XCUIRemote.shared.press(.select)
        guard app.sidebarItem(section).waitForNonExistence(timeout: 5) else {
            try captureAndFail("The sidebar stayed open after picking \(section.rawValue)", in: app)
        }
    }

    /// Presses Left until focus has passed the page's left edge into the sidebar.
    func openSidebar(in app: XCUIApplication, maxPresses: Int = 8) throws {
        for _ in 0..<maxPresses where app.focusedSidebarSection == nil { press(.left, in: app, timeout: 2) }
        guard app.focusedSidebarSection != nil else {
            try captureAndFail("Left did not open the sidebar", in: app)
        }
    }

    /// Moves focus down Home until a regular video card has it, as which rows come first
    /// (Continue Watching, Shorts, Playlists) depends on the account and its history. Returns the
    /// card's identifier, or nil when no press reaches one.
    func focusVideoCard(in app: XCUIApplication, maxPresses: Int = 8) -> String? {
        waitForSidebarToClose(in: app)
        let card = app.focusedElement(prefix: "video.card.")
        for _ in 0..<maxPresses {
            if card.exists { return card.identifier }
            guard press(.down, in: app) else { return nil }
        }
        return card.exists ? card.identifier : nil
    }

    /// Presses Back until the player whose title is `title` closes. Every video starts with the
    /// transport bar showing, and Back while it shows only hides it, so a second press can be
    /// needed. Returns false if the player is still open after two presses.
    func closePlayer(_ title: XCUIElement, timeout: TimeInterval = 4) -> Bool {
        for _ in 0..<2 {
            XCUIRemote.shared.press(.menu)
            if title.waitForNonExistence(timeout: timeout) { return true }
        }
        return false
    }

    func assertStays(
        _ element: XCUIElement,
        for duration: TimeInterval,
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        gone.isInverted = true
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: duration), .completed, message, file: file, line: line)
    }
}
