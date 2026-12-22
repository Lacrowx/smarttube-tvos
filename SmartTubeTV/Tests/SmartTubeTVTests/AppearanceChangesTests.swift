import SmartTubeCore
import Testing

@testable import SmartTubeTV

/// Settings that change how the open page looks.
@MainActor
struct AppearanceChangesTests {
    @Test("A Home row is drawn again when the card size changes")
    func rowFollowsCardSize() {
        func row(_ size: CardSize) -> TVHomeRowView {
            TVHomeRowView(
                row: HomeRow(source: .builtIn(.shorts)), cardSize: size,
                onSelectVideo: { _ in }, onSelectPlaylist: { _ in })
        }
        #expect(row(.medium) == row(.medium))
        #expect(row(.medium) != row(.small))
    }
}
