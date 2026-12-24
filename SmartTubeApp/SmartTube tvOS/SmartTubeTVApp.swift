import SmartTubeTV
import SwiftUI

@main
struct SmartTubeTVApp: App {
    /// Built once: the shared client, stores and long-lived view models.
    @State private var services: AppServices
    @Environment(\.scenePhase) private var scenePhase

    init() {
        UserDefaultsSizeWatch.start()
        _services = State(initialValue: AppServices())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .appServices(services)
                .onChange(of: services.auth.accessToken, initial: true) { _, _ in
                    warmUpSolverIfSignedIn()
                }
                .onChange(of: servesPhonePage, initial: true) { _, serves in
                    services.phonePage.setRunning(serves)
                }
        }
        // The refresh timer doesn't run while the Apple TV sleeps, so the token can be
        // expired on wake; refresh it before Home and the player use it.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await services.auth.refreshIfNeeded()
                    services.auth.handleForeground()
                }
                warmUpSolverIfSignedIn()
                services.prepareForPlayback()
            }
        }
    }

    private var servesPhonePage: Bool {
        services.settings.settings.phonePageEnabled && scenePhase != .background
    }

    /// The signed-in stream routes solve YouTube's `n` challenge; preparing the solver ahead
    /// makes the first video start sooner. Re-run on wake picks up a newer player script.
    private func warmUpSolverIfSignedIn() {
        guard services.auth.accessToken != nil else { return }
        NChallengeSolverWarmUp.start()
    }
}
