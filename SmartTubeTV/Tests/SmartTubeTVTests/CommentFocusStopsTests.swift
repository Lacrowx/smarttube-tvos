import CoreGraphics
import Testing

@testable import SmartTubeTV

@Suite("Comment focus stops")
struct CommentFocusStopsTests {
    @Test(
        "A comment taller than one stop gets as many as it takes",
        arguments: [(0, 1), (200, 1), (700, 1), (701, 2), (1400, 2), (2100, 3), (2101, 4)])
    func count(height: Int, stops: Int) {
        #expect(CommentFocusStops.count(forHeight: CGFloat(height)) == stops)
    }
}
