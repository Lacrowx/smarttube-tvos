import SmartTubeCore
import SwiftUI

// MARK: - SidebarAccountFooter
//
// The account at the bottom of the sidebar: whose it is, or Sign In. It opens a sheet, as a page
// would open behind the sidebar, which keeps the focus.

extension View {
    /// The app always has the footer; the check is there for the package's lower minimum.
    @ViewBuilder func sidebarAccountFooter() -> some View {
        if #available(tvOS 27.0, *) {
            modifier(SidebarAccountFooter())
        } else {
            self
        }
    }
}

@available(tvOS 27.0, *)
private struct SidebarAccountFooter: ViewModifier {
    private enum Sheet: Identifiable {
        case signIn, channels
        var id: Self { self }
    }

    @State private var sheet: Sheet?
    @Environment(AuthService.self) private var auth

    func body(content: Content) -> some View {
        content
            .tabViewSidebarFooter {
                SidebarAccountButton { sheet = auth.isSignedIn ? .channels : .signIn }
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .signIn: SignInView()
                case .channels: ChannelSwitcherSheet()
                }
            }
    }
}

/// Behind the Settings PIN, like the switcher in Settings.
private struct ChannelSwitcherSheet: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var isUnlocked = false

    var body: some View {
        Group {
            if let pinHash = store.settings.settingsPINHash, !isUnlocked {
                SettingsPINLockView(expectedHash: pinHash) { isUnlocked = true }
            } else {
                VStack(spacing: 30) {
                    Text("Channel")
                        .font(.title3)
                    ChannelSwitcherView { dismiss() }
                        // Room for a focused row, and an end before the title and Close.
                        .padding(20)
                        .clipped()
                    // Also what the remote can focus while the channels load.
                    Button("Close") { dismiss() }
                }
                .padding(50)
            }
        }
        // A sheet is as large as its content, which would be the spinner first.
        .frame(width: 1000, height: 840)
        // Whoever opens the app next has to enter the PIN.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { isUnlocked = false }
        }
    }
}

private struct SidebarAccountButton: View {
    let action: () -> Void
    @Environment(AuthService.self) private var auth

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                if auth.isSignedIn {
                    AvatarImage(url: auth.accountAvatarURL, size: 44)
                    Text(auth.accountName ?? String(localized: "Account"))
                } else {
                    Image(systemName: AppSymbol.personCircle)
                    Text("Sign In")
                }
            }
            .font(.callout)
            .lineLimit(1)
            .padding(.leading, 10)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        }
        .accessibilityIdentifier(AccessibilityID.sidebarAccount)
    }
}
