import XCTest

// MARK: - TVLibraryUITests
//
// Run against the "SmartTube tvOS" tvOS scheme:
//   xcodebuild test -workspace SmartTube.xcworkspace -scheme "SmartTube tvOS"
//     -destination "id=<simulator-udid>"
//     -only-testing:SmartTubeTVUITests/TVLibraryUITests

final class TVLibraryUITests: XCTestCase {

    private var app: XCUIApplication!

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

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", identifier))
            .firstMatch
    }

    // MARK: - Tests

    func testEachSectionOpensFromTheSidebar() throws {
        let pages: [(SidebarSection, String)] = [
            (.subscriptions, "library.subs"), (.history, "library.history"),
            (.playlists, "library.playlists"), (.channels, "library.channels"), (.live, "live"),
        ]
        for (section, page) in pages {
            try openSection(section, in: app)
            XCTAssertTrue(element(page).waitForExistence(timeout: 10), "\(section.rawValue) did not open \(page)")
        }
    }

    /// The first stream has the focus, not the region above it. Picks another region and puts the first one back.
    func testLiveRegionCanBeSwitched() throws {
        try openSection(.live, in: app)
        XCTAssertTrue(
            app.focusedElement(prefix: "video.card.").waitForExistence(timeout: 20), "No stream has the focus")
        XCUIRemote.shared.press(.up)
        let region = element("live.region")
        XCTAssertTrue(app.focusedElement(prefix: "video.card.").waitForNonExistence(timeout: 5), "Up did nothing")
        let ownRegion = region.label

        try pickRegion(.down)
        expectRegion(region, toBe: false, ownRegion)
        try pickRegion(.up)
        expectRegion(region, toBe: true, ownRegion)
    }

    /// Down from the Apple TV's region, the first one, leads to a country; Up from there leads back.
    private func pickRegion(_ direction: XCUIRemote.Button) throws {
        XCUIRemote.shared.press(.select)
        let own = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Apple TV's Region")).firstMatch
        XCTAssertTrue(own.waitForExistence(timeout: 5), "The regions did not open")
        XCUIRemote.shared.press(direction)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(own.waitForNonExistence(timeout: 5), "The regions did not close")
    }

    private func expectRegion(_ region: XCUIElement, toBe isSame: Bool, _ label: String) {
        let predicate = NSPredicate(format: isSame ? "label == %@" : "label != %@", label)
        let result = XCTWaiter().wait(for: [expectation(for: predicate, evaluatedWith: region)], timeout: 5)
        XCTAssertEqual(result, .completed, "The region is \(region.label), after \(label)")
    }

    func testNavigatingBackFromLibraryRestoresHomeFeed() throws {
        try openSection(.subscriptions, in: app)
        XCTAssertTrue(element("library.subs").waitForExistence(timeout: 10), "Subscriptions did not open")
        try openSection(.home, in: app)
        XCTAssertTrue(element("home.feed").waitForExistence(timeout: 10), "home.feed did not reappear")
    }
}
