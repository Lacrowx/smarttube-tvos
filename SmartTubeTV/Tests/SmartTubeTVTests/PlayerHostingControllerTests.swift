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

    @Test("They find the app's services, which UIKit doesn't pass on")
    func servicesReachThePage() {
        let services = AppServices()
        var settings: SettingsStore?
        var api: InnerTubeAPI?
        let controller = PlayerHostingController(
            services: services,
            page: Page {
                settings = $0
                api = $1
            })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.rootViewController = controller
        window.isHidden = false
        window.layoutIfNeeded()

        #expect(settings === services.settings)
        #expect(api === services.api)
    }
}
