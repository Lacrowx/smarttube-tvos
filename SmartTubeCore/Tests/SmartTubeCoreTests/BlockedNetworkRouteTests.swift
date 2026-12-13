import Testing

@testable import SmartTubeCore

@Suite("BlockedNetworkRoute")
struct BlockedNetworkRouteTests {

    @Test func av1NamesOnlyTheStream() {
        #expect(BlockedNetworkRoute.av1.label == "AV1")
    }

    @Test func vp9SaysWhetherItIsHDR() {
        #expect(BlockedNetworkRoute.vp9(hdr: false).label == "VP9 (WebM → HLS)")
        #expect(BlockedNetworkRoute.vp9(hdr: true).label == "VP9 HDR (WebM → HLS)")
    }

    @Test func noticeSaysTheNetworkIsBlockedAndNamesTheRoute() {
        #expect(
            BlockedNetworkRoute.vp9(hdr: true).notice
                == "Network blocked by YouTube · playing with the TV sign-in: VP9 HDR (WebM → HLS)")
    }
}
