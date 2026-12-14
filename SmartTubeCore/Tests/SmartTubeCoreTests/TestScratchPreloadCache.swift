import Foundation

@testable import SmartTubeCore

// MARK: - Preload caches for tests

/// This test process's folder for preload caches' disk stores, instead of the app's shared
/// st-video-cache folder.
private let scratchCacheFolder = FileManager.default.temporaryDirectory
    .appendingPathComponent("smarttube-test-video-cache-\(UUID().uuidString)", isDirectory: true)

/// Removes the folder when the test process exits.
private let scratchCacheFolderCleanup: Bool = {
    atexit { try? FileManager.default.removeItem(at: scratchCacheFolder) }
    return true
}()

/// A preload cache of its own: its disk store has a folder no other test uses (removed when the
/// test process exits), and it watches no network path, so the Wi-Fi limits apply.
func scratchPreloadCache() -> VideoPreloadCache {
    _ = scratchCacheFolderCleanup
    return VideoPreloadCache(
        disk: VideoDiskCache(cacheDir: scratchCacheFolder.appendingPathComponent(UUID().uuidString)),
        monitorsNetworkPath: false)
}
