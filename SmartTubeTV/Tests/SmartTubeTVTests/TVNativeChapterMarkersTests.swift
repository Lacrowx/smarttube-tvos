import AVFoundation
import SmartTubeCore
import Testing

@testable import SmartTubeTV

@Suite("Chapter markers of the native player")
@MainActor
struct TVNativeChapterMarkersTests {

    @Test("a chapter with an image carries artwork, one without only its title")
    func artwork() throws {
        let item = AVPlayerItem(url: URL(filePath: "/dev/null"))
        let image = try #require(URL(string: "https://i.ytimg.com/vi/x/hqdefault_0.jpg"))
        TVNativeChapterMarkers.apply(
            [Chapter(title: "Intro", startTime: 0, thumbnailURL: image), Chapter(title: "Quiz", startTime: 90)],
            to: item)
        let markers = try #require(item.navigationMarkerGroups.first?.timedNavigationMarkers)
        #expect(
            markers.map { $0.items.map(\.identifier) } == [
                [.commonIdentifierTitle, .commonIdentifierArtwork], [.commonIdentifierTitle],
            ])
    }
}
