import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - VideoGroupTests

@Suite("Video Group")
struct VideoGroupTests {

    @Test func videoGroupAppend() {
        var group = VideoGroup(
            title: "Home",
            videos: [
                Video(id: "1", title: "V1", channelTitle: "C")
            ])
        group.videos.append(Video(id: "2", title: "V2", channelTitle: "C"))
        #expect(group.videos.count == 2)
    }
}
