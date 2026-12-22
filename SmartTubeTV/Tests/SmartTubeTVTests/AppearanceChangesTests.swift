import SmartTubeCore
import Testing

@testable import SmartTubeTV

/// Settings that change how the open page looks.
@MainActor
struct AppearanceChangesTests {
    @Test("Back at System, the app asks for the Apple TV's own appearance until it shows")
    func themeGoesBackToSystem() {
        var memory = ThemeMemory()
        memory.appShows(.dark, theme: .light)
        memory.appShows(.light, theme: .light)
        #expect(memory.systemScheme == .dark)

        memory.themeChanged(from: .light, to: .system)
        #expect(memory.restoring == .dark)
        memory.appShows(.dark, theme: .system)
        #expect(memory.restoring == nil)
    }

    @Test("At System, the Apple TV's change of appearance is remembered")
    func systemChangeIsRemembered() {
        var memory = ThemeMemory()
        memory.appShows(.dark, theme: .system)
        memory.appShows(.light, theme: .system)
        #expect(memory.systemScheme == .light)

        // Already as the Apple TV shows it: nothing to ask for.
        memory.themeChanged(from: .light, to: .system)
        #expect(memory.restoring == nil)
    }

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
