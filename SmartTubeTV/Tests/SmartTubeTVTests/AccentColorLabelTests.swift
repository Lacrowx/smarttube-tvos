import SwiftUI
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Text on the accent colour")
struct AccentColorLabelTests {
    @Test("Is black on yellow and mint, white on the others", arguments: AppSettings.AccentColorChoice.allCases)
    func labelColor(on accent: AppSettings.AccentColorChoice) {
        let bright: Set<AppSettings.AccentColorChoice> = [.yellow, .mint]
        #expect(accent.labelColor == (bright.contains(accent) ? Color.black : .white))
    }
}
