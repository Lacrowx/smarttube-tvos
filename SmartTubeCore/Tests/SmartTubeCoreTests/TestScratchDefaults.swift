import Foundation

// MARK: - UserDefaults suites for tests

/// This test process's folder for UserDefaults suites. A suite named by a path keeps its plist
/// there instead of in ~/Library/Preferences, where unique per-test suites used to pile up.
private let scratchFolder = FileManager.default.temporaryDirectory
    .appendingPathComponent("smarttube-test-defaults-\(UUID().uuidString)", isDirectory: true)

/// Creates the folder once and removes it when the test process exits.
private let scratchFolderReady: Bool = {
    try? FileManager.default.createDirectory(at: scratchFolder, withIntermediateDirectories: true)
    atexit { try? FileManager.default.removeItem(at: scratchFolder) }
    return true
}()

/// A UserDefaults suite name no other test (or test run) uses. Its plist lives in a temporary
/// folder that is removed when the test process exits.
func scratchSuiteName(_ prefix: String) -> String {
    _ = scratchFolderReady
    return scratchFolder.appendingPathComponent("\(prefix)-\(UUID().uuidString)").path
}

/// UserDefaults of a suite no other test uses (see `scratchSuiteName`).
func scratchDefaults(_ prefix: String) -> UserDefaults {
    // Only the app's own bundle ID or the global domain's name give nil; a path never does.
    UserDefaults(suiteName: scratchSuiteName(prefix)) ?? .standard
}
