import SmartTubeCore
import SwiftUI

// MARK: - SignInPrompt
//
// Asks for a sign-in when a network block keeps the video, or its best picture or sound, from
// playing (`PlaybackViewModel.signInReason`). After it the video plays at once, where it was.

private struct SignInPrompt: ViewModifier {
    let vm: PlaybackViewModel
    @Environment(AuthService.self) private var auth
    @Environment(AppServices.self) private var services
    @State private var isAsking = false
    @State private var isSigningIn = false
    @State private var accountBefore = 0

    func body(content: Content) -> some View {
        content
            .onChange(of: vm.signInReason) { _, reason in
                isAsking = reason.map { services.signInOffers.allows($0) } ?? false
            }
            .alert(title, isPresented: $isAsking, presenting: vm.signInReason) { reason in
                Button("Sign In") { isSigningIn = true }
                    .accessibilityIdentifier(AccessibilityID.playerSignIn)
                Button("Not Now", role: .cancel) { services.signInOffers.declined(reason) }
            } message: { reason in
                Text(message(for: reason))
            }
            .fullScreenCover(isPresented: $isSigningIn) {
                SignInView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background, ignoresSafeAreaEdges: .all)
            }
            .onChange(of: isSigningIn) { _, isShown in
                if isShown {
                    accountBefore = auth.accountGeneration
                    vm.suspend()
                } else if auth.isSignedIn, auth.accountGeneration != accountBefore {
                    Task { await vm.playAgain(signedInWith: auth.accessToken) }
                } else {
                    vm.returnFromPage()
                }
            }
    }

    private var title: LocalizedStringKey {
        vm.signInReason == .fullQuality ? "Sign In for Full Quality" : "Sign In to Play This Video"
    }

    private func message(for reason: SignInReason) -> LocalizedStringKey {
        if vm.hasAuthToken {
            return "YouTube no longer accepts your sign-in. Sign in with Google again, and the video plays right away."
        }
        return switch reason {
        case .toPlay:
            "YouTube is blocking playback on this network. Sign in with Google, and the video plays right away."
        case .fullQuality:
            "YouTube is limiting this network, so the video may be missing its best picture or sound. Sign in with Google to get them back."
        }
    }
}

extension View {
    /// Asks for a sign-in when that would help the video `vm` plays.
    func signInPrompt(for vm: PlaybackViewModel) -> some View {
        modifier(SignInPrompt(vm: vm))
    }
}

/// Which sign-ins the player may still ask for. A video that plays with less quality isn't
/// interrupted again for a day once the user said no.
@MainActor
final class SignInOffers {
    private static let pause: TimeInterval = 24 * 60 * 60
    private var declinedAt: Date?

    func allows(_ reason: SignInReason, now: Date = Date()) -> Bool {
        guard reason == .fullQuality, let declinedAt else { return true }
        return now.timeIntervalSince(declinedAt) >= Self.pause
    }

    func declined(_ reason: SignInReason, now: Date = Date()) {
        if reason == .fullQuality { declinedAt = now }
    }
}
