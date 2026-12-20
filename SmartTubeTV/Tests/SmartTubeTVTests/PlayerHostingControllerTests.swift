import SwiftUI
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Pages inside Apple's player")
@MainActor
struct PlayerHostingControllerTests {
    private struct Page: View {
        @Environment(SettingsStore.self) private var settings
        @Environment(\.innerTubeAPI) private var api
        let read: (SettingsStore, InnerTubeAPI) -> Void

        var body: some View {
            read(settings, api)
            return Color.clear
        }
    }

    private struct LookPage: View {
        @Environment(\.accentChoice) private var accent
        @Environment(\.cardDensity) private var density
        let read: (AppSettings.AccentColorChoice, CardDensity) -> Void

        var body: some View {
            read(accent, density)
            return Color.clear
        }
    }

    private func show(_ controller: UIViewController) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.rootViewController = controller
        window.isHidden = false
        window.layoutIfNeeded()
    }

    @Test("They find the app's services, which UIKit doesn't pass on")
    func servicesReachThePage() {
        let services = AppServices()
        var settings: SettingsStore?
        var api: InnerTubeAPI?
        show(
            PlayerHostingController(
                services: services,
                page: Page {
                    settings = $0
                    api = $1
                }))

        #expect(settings === services.settings)
        #expect(api === services.api)
    }

    @Test("Their cards have the accent colour and the size Settings give")
    func lookReachesThePage() {
        let services = AppServices()
        let before = services.settings.settings
        defer { services.settings.settings = before }
        services.settings.settings.accentColor = .mint
        services.settings.settings.compactThumbnails = true
        var accent: AppSettings.AccentColorChoice?
        var density: CardDensity?
        show(
            PlayerHostingController(
                services: services,
                page: LookPage {
                    accent = $0
                    density = $1
                }))

        #expect(accent == .mint)
        #expect(density == .compact)
    }
}
