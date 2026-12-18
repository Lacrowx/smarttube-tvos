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

extension XCUIApplication {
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

    /// Moves focus down Home until a regular video card has it, as which rows come first
    /// (Continue Watching, Shorts, Playlists) depends on the account and its history. Returns the
    /// card's identifier, or nil when no press reaches one.
    func focusVideoCard(in app: XCUIApplication, maxPresses: Int = 8) -> String? {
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
