import SwiftUI
import Testing

@testable import SmartTubeTV

@Suite("Moving along a row")
struct LayoutDirectionTests {
    @Test("The next item is to the right, in Arabic to the left")
    func towardsNext() {
        #expect(LayoutDirection.leftToRight.towardsNext == .right)
        #expect(LayoutDirection.rightToLeft.towardsNext == .left)
    }
}
