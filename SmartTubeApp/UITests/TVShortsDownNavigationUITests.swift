#if os(tvOS)
import XCTest

// MARK: - TVShortsDownNavigationUITests
//
// Regression test: pressing DOWN from the Shorts row must leave it and reach the next row.
//
// Navigation path (Home rows, Shorts visible):
//   tab bar →(↓)→ featured Play →(↓ …)→ Shorts row →(↓)→ next row
//
// Run:
//   xcodebuild test -workspace SmartTube.xcworkspace -scheme "SmartTube tvOS" \
//     -destination "id=<simulator-udid>" \
//     -only-testing:SmartTubeTVUITests/TVShortsDownNavigationUITests

final class TVShortsDownNavigationUITests: XCTestCase {

    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared
    /// Above Shorts: the featured card, Continue Watching, Subscriptions and two Because You
    /// Watched grids of two lines each.
    private let maxDownsToShorts = 10

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    override func tearDownWithError() throws { app = nil }

    // MARK: - Helpers

    private func focusedIdentifier() -> String? {
        let pred = NSPredicate(format: "hasFocus == true")
        return app.descendants(matching: .any).matching(pred).firstMatch.identifier.nilIfEmpty
    }

    private func anyFocused(prefix: String) -> Bool {
        let pred = NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", prefix)
        return app.descendants(matching: .any).matching(pred).firstMatch.exists
    }

    private func snap(_ label: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = label
        shot.lifetime = .keepAlways
        add(shot)
    }

    // MARK: - Test

    /// Moves down row by row until a Shorts card has focus, then presses DOWN once more and
    /// verifies focus left the Shorts row.
    func test_DownFromShortsRow_ReachesNextRow() throws {
        let feed = app.descendants(matching: .any)["home.feed"]
        guard feed.waitForExistence(timeout: 20) else {
            try captureAndSkip("home.feed did not appear — Home tab not loaded", in: app)
        }
        // The rows are lazy: the Shorts row joins the accessibility tree only once it is
        // scrolled into view, so move down first and check afterwards.
        let cards = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'video.card.'"))
        guard cards.firstMatch.waitForExistence(timeout: 30) else {
            try captureAndSkip("No video cards on Home after 30 s — network unavailable or feed empty", in: app)
        }

        var downs = 0
        while !anyFocused(prefix: "shorts.card."), downs < maxDownsToShorts {
            remote.press(.down)
            Thread.sleep(forTimeInterval: 0.8)
            downs += 1
        }
        snap("1-on-shorts")
        guard anyFocused(prefix: "shorts.card.") else {
            try captureAndSkip(
                "Shorts row not reached after \(downs) DOWNs (hidden or not in feed) — focused: \(focusedIdentifier() ?? "<nothing>")",
                in: app)
        }

        remote.press(.down)
        Thread.sleep(forTimeInterval: 0.8)
        snap("2-after-down-from-shorts")

        XCTAssertFalse(
            anyFocused(prefix: "shorts.card."),
            "A Shorts card still has focus after DOWN — DOWN does not leave the Shorts row. "
                + "focused: \(focusedIdentifier() ?? "<nothing>")"
        )
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
#endif
