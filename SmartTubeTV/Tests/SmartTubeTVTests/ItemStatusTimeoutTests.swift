import AVFoundation
import Foundation
import Testing

@testable import SmartTubeTV

// MARK: - ItemStatusTimeoutTests
//
// A route waiting for its item must give up when the item stays neither ready nor failed.
// An item that is never handed to a player stays `.unknown`.

@Suite("Item status timeout")
@MainActor
struct ItemStatusTimeoutTests {

    @Test func finishesWhenTheItemStaysUnknown() async {
        let item = AVPlayerItem(url: URL(string: "https://example.invalid/master.m3u8")!)
        var statuses: [AVPlayerItem.Status] = []
        for await status in item.statusStream(timeout: .milliseconds(50)) { statuses.append(status) }
        #expect(statuses == [.unknown])
    }

}
