import XCTest

// MARK: - UITestHelpers
//
// Shared utilities reused across all UI test suites.

// MARK: - XCTestCase diagnostic helpers

extension XCTestCase {

    /// Captures a screenshot and accessibility-tree dump, attaches both with
    /// `keepAlways` lifetime, then throws `XCTSkip` with the given reason.
    ///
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

    /// Captures a screenshot and accessibility-tree dump and attaches both with
    /// `keepAlways` lifetime. Call this immediately before an assertion that may
    /// fail to provide visual context in the result bundle.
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
    /// The element with `identifier`, matched only while it has focus.
    func focusedElement(_ identifier: String) -> XCUIElement {
        descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND hasFocus == true", identifier))
            .firstMatch
    }

    /// The focused element whose identifier starts with `prefix`, if there is one.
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

    /// Lets `duration` seconds pass, failing as soon as `element` disappears.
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
