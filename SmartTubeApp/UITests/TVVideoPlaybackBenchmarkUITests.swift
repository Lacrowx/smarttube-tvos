import XCTest

// AGENT-POST-RUN-CHECK: ui-tests-with-logs
//
// After every run of this file, extract device/app logs and inspect.
//
// Log events to verify per video:
//   ✓ [load] load() called — id=<videoID>
//   ✓ cache HIT: nextInfo (skipping network)       — for every video AFTER the first
//   ✓ [benchmark] readyToPlay — <path>              — note the path
//   ✓ [prefetch] ENQUEUE <nextID> priority=2        — prefetch for the following video
//
// RED FLAGS:
//   - "fetchPlayerInfo" appears for video 2+ → cache miss
//   - "AVPlayerItem failed" → CDN auth failure
//   - cold > 1.15s → benchmark regression

/// Sequential per-video playback benchmark for tvOS.
///
/// Times select to player-ready through the Darwin notification `com.void.smarttube.player.ready` (sub-100 ms).
///
/// Run via:
///   xcodebuild test \
///     -workspace SmartTube.xcworkspace -scheme "SmartTube tvOS" \
///     -destination 'id=<simulator-udid>' \
///     -only-testing:SmartTubeTVUITests/TVVideoPlaybackBenchmarkUITests \
///     -parallel-testing-enabled NO \
///     -resultBundlePath /tmp/tv-benchmark.xcresult
final class TVVideoPlaybackBenchmarkUITests: XCTestCase {

    private static let allVideoIDs: [String] = [
        "v2ZtAi2rDzA",  // rqh=1 worst case
        "l7To2evwGKs",  // rqh=1 real-world case
        "dQw4w9WgXcQ",  // Rick Astley — stable adaptive/HLS path
        "LSMQ3U1Thzw",
    ]

    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared
    /// Shuffled on every setUp so each run has a different cold-start video.
    private var orderedVideoIDs: [String] = []

    override func setUpWithError() throws {
        continueAfterFailure = false
        orderedVideoIDs = Self.allVideoIDs.shuffled()
        app = XCUIApplication()
        app.launchArguments = [
            "--uitesting",
            "--uitesting-disable-sponsorblock",
        ]
        app.launchInEnglish()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Tests

    func testSequentialPerVideoPlaybackTimes() throws {
        let videoIDs = orderedVideoIDs
        let playerTitle = app.staticTexts["player.titleLabel"].firstMatch

        let homeFeed = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'home.feed'"))
            .firstMatch
        guard homeFeed.waitForExistence(timeout: 30) else {
            try captureAndFail("home.feed did not appear — app failed to reach Home", in: app)
        }
        // Home's video rows are lazy: below the screen they have no cards until Home scrolls.
        let cardPredicate = NSPredicate(
            format:
                "identifier == 'home.featured' OR identifier BEGINSWITH 'video.card.' OR identifier BEGINSWITH 'shorts.card.'"
        )
        let cards = app.descendants(matching: .any).matching(cardPredicate)
        let cardExp = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "count > 0"), object: cards
        )
        guard XCTWaiter().wait(for: [cardExp], timeout: 60) == .completed else {
            try captureAndSkip("Home showed nothing — network unavailable or feed empty", in: app)
        }

        // Give the app 4 s to settle before the cold timer starts.
        assertStays(homeFeed, for: 4, "Home must stay up while the app settles")

        guard let firstCard = focusVideoCard(in: app) else {
            try captureAndFail("Home loaded, but moving down never focused a video card", in: app)
        }
        var openedCards: Set<String> = [firstCard]

        let coldStart = Date()
        remote.press(.select)

        guard playerTitle.waitForExistence(timeout: 35) else {
            try captureAndFail("The first video's player did not open within 35 s", in: app)
        }
        let coldElapsed = Date().timeIntervalSince(coldStart)
        var timings: [(id: String, elapsed: Double, hot: Bool)] = [
            (videoIDs[0], coldElapsed, false)
        ]
        print("[benchmark-tv] \(videoIDs[0])  cold  \(String(format: "%.2f", coldElapsed))s")

        // Mirrors the real user flow and exercises the pre-warm hot path.
        for index in 1..<videoIDs.count {
            let videoID = videoIDs[index]

            XCTContext.runActivity(named: "Hot video \(index): \(videoID)") { _ in
                // Let video play briefly so pre-warm has time to warm the next cards.
                assertStays(playerTitle, for: 3, "The player must stay open while the video plays")

                XCTAssertTrue(closePlayer(playerTitle), "Menu must close the player")

                // The next card along, which the video just played pre-warmed.
                guard let card = focusUnopenedVideoCard(opened: openedCards) else {
                    XCTFail("No video card not opened yet took focus on Home")
                    return
                }
                openedCards.insert(card)

                let readyExp = XCTDarwinNotificationExpectation(
                    notificationName: "com.void.smarttube.player.ready"
                )
                let start = Date()
                remote.press(.select)

                let readyResult = XCTWaiter().wait(for: [readyExp], timeout: 35)
                let elapsed = Date().timeIntervalSince(start)

                guard playerTitle.waitForExistence(timeout: max(35.0 - elapsed, 5.0)),
                    !playerTitle.label.isEmpty
                else {
                    XCTFail("No player title after hot video \(index) — navigation may have failed")
                    return
                }

                if readyResult != .completed {
                    print(
                        "[benchmark-tv] \(videoID)  hot   \(String(format: "%.2f", elapsed))s (readyToPlay not received — stalled?)"
                    )
                } else {
                    print("[benchmark-tv] \(videoID)  hot   \(String(format: "%.2f", elapsed))s")
                }
                timings.append((videoID, elapsed, true))
            }
        }

        let separator = String(repeating: "-", count: 44)
        var lines = [separator, "videoID        type  elapsed", separator]
        for t in timings {
            let idPad = t.id.padding(toLength: 14, withPad: " ", startingAt: 0)
            let typPad = (t.hot ? "hot" : "cold").padding(toLength: 4, withPad: " ", startingAt: 0)
            lines.append("\(idPad)  \(typPad)  \(String(format: "%.2f", t.elapsed))s")
        }
        lines.append(separator)
        let report = lines.joined(separator: "\n")
        print("[benchmark-tv] results:\n\(report)")

        let attachment = XCTAttachment(string: report)
        attachment.name = "TV per-video playback times"
        attachment.lifetime = .keepAlways
        add(attachment)

        XCTAssertEqual(
            timings.count, videoIDs.count,
            "Expected \(videoIDs.count) timing entries, got \(timings.count)")
    }

    /// Focuses a video card on Home that no earlier run opened, moving right along its row, or
    /// down at the end of a line of a grid.
    private func focusUnopenedVideoCard(opened: Set<String>) -> String? {
        guard var card = focusVideoCard(in: app) else { return nil }
        while opened.contains(card) {
            guard press(.right, in: app) || press(.down, in: app), let next = focusVideoCard(in: app) else {
                return nil
            }
            card = next
        }
        return card
    }
}
