import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - HLSManifestCacheSourceTests
//
// Variant playlists are signed for the client that fetched them. One client's variants must
// never be offered to another client's attempt for the same video.

@Suite("HLS manifest cache per stream source")
struct HLSManifestCacheSourceTests {

    private let visionOSVariants: [Int: URL] = [2160: URL(string: "https://example.com/visionos/2160.m3u8")!]

    @Test func anotherSourceMissesTheEntry() {
        var cache = HLSManifestCache()
        cache.store(visionOSVariants, for: "vid", source: "VisionOS")
        #expect(cache.variants(for: "vid", source: "iOS") == nil)
        #expect(cache.variants(for: "vid", source: "VisionOS") == visionOSVariants)
    }

    @Test func invalidatingOneSourceKeepsTheOthers() {
        var cache = HLSManifestCache()
        cache.store(visionOSVariants, for: "vid", source: "VisionOS")
        cache.store([720: URL(string: "https://example.com/ios/720.m3u8")!], for: "vid", source: "iOS")
        cache.invalidate(for: "vid", source: "iOS")
        #expect(cache.variants(for: "vid", source: "iOS") == nil)
        #expect(cache.variants(for: "vid", source: "VisionOS") == visionOSVariants)
    }

    @Test func invalidatingTheVideoDropsEverySource() {
        var cache = HLSManifestCache()
        cache.store(visionOSVariants, for: "vid", source: "VisionOS")
        cache.store(visionOSVariants, for: "vid", source: "iOS")
        cache.store(visionOSVariants, for: "other", source: "iOS")
        cache.invalidate(for: "vid")
        #expect(cache.variants(for: "vid", source: "VisionOS") == nil)
        #expect(cache.variants(for: "vid", source: "iOS") == nil)
        #expect(cache.variants(for: "other", source: "iOS") == visionOSVariants)
    }

    @Test(arguments: [
        ("iOS[1]/HLS", "iOS"),
        ("iOS[2]/HLS-late", "iOS"),
        ("TVEmbedded[1]/HLS", "TVEmbedded"),
        ("VisionOS", "VisionOS"),
        ("VR→HLS/upgrade/MWEB", "VR→HLS/upgrade/MWEB"),
        ("VR→HLS/upgrade/TVEmbed", "VR→HLS/upgrade/TVEmbed"),
    ])
    func sourceComesFromTheAttemptLabel(label: String, source: String) {
        #expect(HLSManifestCache.source(forAttemptLabel: label) == source)
    }
}
