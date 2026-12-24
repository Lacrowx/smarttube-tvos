import Observation
import SmartTubeCore
import SwiftUI

// MARK: - AppServices
//
// The composition root: the app's shared InnerTubeAPI, its stores and the view models that live
// as long as the app. Built once by the app entry and handed to the views through the
// environment (`appServices(_:)`), so no screen builds its own client. A screen's own view
// model (Library, Channel, Playlist) is built once by the screen, from this `api`.

@MainActor
@Observable
public final class AppServices {
    /// The one signed-in client every screen and the player use.
    public let api: InnerTubeAPI
    public let auth: AuthService
    public let settings: SettingsStore
    public let search: SearchViewModel
    public let home: TVHomeFeedViewModel
    public let phonePage: PhonePage
    let signInOffers = SignInOffers()
    // The player, which sits outside the environment, reaches the same stores as `.shared`.
    public let watchLater = WatchLaterMembershipStore.shared
    public let subscriptions = SubscriptionStateStore.shared
    public let videoChannels = VideoChannelStore.shared
    public let aiChannels = AIChannelStore.shared
    public let queue = CurrentQueueStore.shared
    public let localSubscriptions = LocalSubscriptionStore.shared
    public let videoStates = VideoStateStore.shared

    public init() {
        let settings = SettingsStore()
        let api = InnerTubeAPI(authToken: nil)
        let auth = AuthService()
        // A signed-in request that comes back 401 gets one refresh and one retry.
        Task { await api.setTokenRefresher { await auth.refreshAfterUnauthorized(rejecting: $0) } }
        // Prefetching uses this same client, so its requests are signed in and refreshed too.
        Task { await VideoPreloadCache.shared.configure(api: api) }
        self.api = api
        self.auth = auth
        self.settings = settings
        search = SearchViewModel(api: api)
        home = TVHomeFeedViewModel(api: api)
        phonePage = PhonePage()
        phonePage.answers = PhonePageAnswers(
            page: phonePage, api: api, settings: settings, auth: auth, localSubscriptions: localSubscriptions)
    }

    /// Loads ahead what this Apple TV needs for some videos' 4K. Call it when the app comes to the front.
    public func prepareForPlayback() {
        guard PlaybackEnvironment().needsSecondClient(for: settings.settings) else { return }
        Task(priority: .utility) { await api.preparePlayerSession() }
    }

    /// The signed-in account changed (or its token was refreshed).
    func authTokenChanged(_ token: String?) async {
        await api.setAuthToken(token)
        if token != nil { await subscriptions.loadListIfNeeded(api: api) }
    }

    /// Another account, or none (`AuthService.accountGeneration`). The feeds hear of it only
    /// once the API sends the new token, or they would reload with the old one.
    func accountChanged() async {
        let token = auth.accessToken
        await api.setAuthToken(token)
        subscriptions.reset()
        watchLater.reset()
        // Cached like status and tracking URLs belong to the previous account.
        await VideoPreloadCache.shared.evictAuthSensitiveData()
        NotificationCenter.default.post(name: .accountDidChange, object: nil, userInfo: ["signedIn": token != nil])
        if token != nil { await subscriptions.loadListIfNeeded(api: api) }
    }

    /// Hide AI Channels leaves the account's subscriptions and the channels followed without one visible.
    func updateOwnChannels() async {
        let followed = await localSubscriptions.allChannels().map { ($0.id, $0.title) }
        aiChannels.ownChannels = (subscriptions.listedChannels ?? [:]).merging(followed) { listed, _ in listed }
    }
}

/// The stores that are actors: those aren't `@Observable`, so the environment needs a key for each.
extension EnvironmentValues {
    @Entry var queueStore = CurrentQueueStore.shared
    @Entry var localSubscriptions = LocalSubscriptionStore.shared
    @Entry var videoStates = VideoStateStore.shared
}

extension View {
    /// Puts the app's services into the environment of everything below, and has them follow the
    /// account and the settings. For the app's root; a page outside its tree takes `servicesEnvironment`.
    public func appServices(_ services: AppServices) -> some View {
        servicesEnvironment(services)
            .onChange(of: services.auth.accessToken, initial: true) { _, token in
                Task { await services.authTokenChanged(token) }
            }
            .onChange(of: services.settings.settings.recordsYouTubeAnswers, initial: true) { _, records in
                ResponseJournal.shared.recordsEverything = records
            }
            .onChange(of: services.settings.settings.hideAIChannels, initial: true) { _, hides in
                services.aiChannels.setOn(hides)
            }
            .onChange(of: services.subscriptions.listedChannels, initial: true) {
                Task { await services.updateOwnChannels() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .localSubscriptionsDidChange)) { _ in
                Task { await services.updateOwnChannels() }
            }
            .onChange(of: services.auth.accountGeneration) {
                Task { await services.accountChanged() }
            }
    }

    /// The services for views that read them.
    func servicesEnvironment(_ services: AppServices) -> some View {
        environment(services)
            .environment(services.auth)
            .environment(services.settings)
            .environment(services.search)
            .environment(services.home)
            .environment(services.watchLater)
            .environment(services.subscriptions)
            .environment(services.videoChannels)
            .environment(services.aiChannels)
            .environment(\.queueStore, services.queue)
            .environment(\.localSubscriptions, services.localSubscriptions)
            .environment(\.videoStates, services.videoStates)
            .environment(\.innerTubeAPI, services.api)
            .environment(\.accentChoice, services.settings.settings.accentColor)
            .environment(\.cardSize, services.settings.settings.cardSize)
    }
}
