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

    func testNavigatingBackFromLibraryRestoresHomeFeed() throws {
        try openSection(.subscriptions, in: app)
        XCTAssertTrue(element("library.subs").waitForExistence(timeout: 10), "Subscriptions did not open")
        try openSection(.home, in: app)
        XCTAssertTrue(element("home.feed").waitForExistence(timeout: 10), "home.feed did not reappear")
    }
}
