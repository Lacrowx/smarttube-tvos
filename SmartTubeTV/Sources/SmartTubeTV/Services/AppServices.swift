import Observation
import SmartTubeCore
import SwiftUI

// MARK: - AppServices
//
// The composition root: the app's shared InnerTubeAPI, its stores and the view models that live
// as long as the app. Built once by the app entry and handed to the views through the
// environment (`appServices(_:)`), so no screen builds its own client or long-lived model.

@MainActor
@Observable
public final class AppServices {
    /// The one signed-in client every screen and the player use.
    public let api: InnerTubeAPI
    public let auth: AuthService
    public let settings: SettingsStore
    public let search: SearchViewModel
    public let home: TVHomeFeedViewModel
    public let browse: BrowseViewModel

    public init() {
        let settings = SettingsStore()
        let api = InnerTubeAPI(authToken: nil)
        let auth = AuthService()
        // A signed-in request that comes back 401 gets one refresh and one retry.
        Task { await api.setTokenRefresher { await auth.refreshAfterUnauthorized() } }
        // Merge point: the prefetch cache gets this same client here
        // (`VideoPreloadCache.configure(api:)`) once that API exists.
        self.api = api
        self.auth = auth
        self.settings = settings
        search = SearchViewModel(api: api)
        home = TVHomeFeedViewModel(api: api)
        browse = BrowseViewModel(api: api)
    }

    /// The signed-in account changed (or its token was refreshed).
    func authTokenChanged(_ token: String?) async {
        await api.setAuthToken(token)
        await browse.updateAuthToken(token)
    }
}

extension View {
    /// Puts the app's services into the environment of everything below.
    public func appServices(_ services: AppServices) -> some View {
        environment(services)
            .environment(services.auth)
            .environment(services.settings)
            .environment(services.search)
            .environment(services.home)
            .environment(services.browse)
            .environment(\.innerTubeAPI, services.api)
            .onChange(of: services.auth.accessToken, initial: true) { _, token in
                Task { await services.authTokenChanged(token) }
            }
            .onChange(of: services.settings.settings.historyState, initial: true) { _, state in
                services.browse.updateHistoryEnabled(state == .enabled)
            }
    }
}
