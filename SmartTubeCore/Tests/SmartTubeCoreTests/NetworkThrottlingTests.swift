import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - NetworkThrottlingTests
//
// What VideoPreloadCache prefetches before the first network path update (Phase K). NWPath
// cannot be constructed in tests; a cache that watches no path stays in that state.

@Suite("Network-aware Throttling")
struct NetworkThrottlingTests {

    @Test("before any path update the Wi-Fi worker cap applies")
    func networkCapDefaultsToWiFi() async {
        #expect(await scratchPreloadCache().networkCap == VideoPreloadCache.maxWorkersWiFi)
    }

    @Test("before any path update every data type but end cards is prefetched")
    func allowedTypesBeforePathUpdate() async {
        let allowed = await scratchPreloadCache().allowedPrefetchDataTypes
        #expect(allowed == ["playerInfo", "nextInfo", "sponsorSegments", "deArrowBranding"])
    }
}

@Suite("Prefetch data types follow the DeArrow setting")
struct PrefetchDeArrowSettingTests {

    @Test("with DeArrow off no DeArrow lookup is prefetched")
    func deArrowOffSkipsLookup() async {
        let types = await scratchPreloadCache().prefetchDataTypes(deArrowEnabled: false)
        #expect(!types.contains("deArrowBranding"))
    }

    @Test("with DeArrow on the network path decides")
    func deArrowOnFollowsPath() async {
        let cache = scratchPreloadCache()
        #expect(await cache.prefetchDataTypes(deArrowEnabled: true) == cache.allowedPrefetchDataTypes)
    }
}
