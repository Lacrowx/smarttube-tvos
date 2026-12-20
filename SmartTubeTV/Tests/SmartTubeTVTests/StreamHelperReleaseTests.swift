import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// What serves a stream (the WebM server, the AV1 playlist loader) stops when the load gets another
// stream, or ends, and not before.

@Suite("Stream helper release")
@MainActor
struct StreamHelperReleaseTests {
    private final class SpyHelper: StreamHelper {
        private(set) var stops = 0
        func stop() { stops += 1 }
    }

    private func stream(_ helper: SpyHelper) -> PreparedStream {
        PreparedStream(
            item: AVPlayerItem(url: URL(filePath: "/dev/null")),
            route: PlaybackRoute(.webM(hdr: false, tvSignIn: .networkBlock)),
            info: PlaybackFixtures.streamlessInfo("v", from: "iOS"), url: nil, formats: [], helper: helper)
    }

    @Test("Another stream stops the last one's helper and keeps its own")
    func anotherStream() {
        let load = PlaybackSession()
        let (first, second) = (SpyHelper(), SpyHelper())
        load.stream = stream(first)
        #expect(first.stops == 0)
        load.stream = stream(second)
        #expect(first.stops == 1)
        #expect(second.stops == 0)
    }

    @Test("stop() keeps the helper of the parked item, end() stops it")
    func endOfTheLoad() {
        let load = PlaybackSession()
        let helper = SpyHelper()
        load.stream = stream(helper)
        load.stop()
        #expect(helper.stops == 0)
        load.end()
        #expect(helper.stops == 1)
    }
}
