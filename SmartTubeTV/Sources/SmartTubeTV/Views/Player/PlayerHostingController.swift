import SwiftUI

/// A SwiftUI page that UIKit's player shows or presents. UIKit passes no environment on, so a view
/// that reads one of the app's services there crashes: every page in the player is made by this.
class PlayerHostingController<Page: View>: UIHostingController<HostedPage<Page>> {
    init(services: AppServices, page: Page? = nil) {
        super.init(rootView: HostedPage(services: services, page: page))
        view.backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Set after the controller is made by a page that needs the controller, to close itself.
    var page: Page? {
        get { rootView.page }
        set { rootView.page = newValue }
    }
}

struct HostedPage<Page: View>: View {
    let services: AppServices
    var page: Page?

    var body: some View {
        page.servicesEnvironment(services)
    }
}
