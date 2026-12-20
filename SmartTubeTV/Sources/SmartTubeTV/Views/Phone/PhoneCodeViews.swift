import SmartTubeCore
import SwiftUI

// MARK: - Settings › Phone

struct PhoneSettingsSections: View {
    @Environment(AppServices.self) private var services

    private var offersDevicePrompt: Bool { PhonePage.canPromptDevices && services.phonePage.url != nil }

    var body: some View {
        @Bindable var store = services.settings
        Section {
            Toggle("Phone Page", isOn: $store.settings.phonePageEnabled)
                .accessibilityIdentifier(AccessibilityID.settingsPhonePage)
            if store.settings.phonePageEnabled {
                if offersDevicePrompt {
                    Button {
                        services.phonePage.promptDevices()
                    } label: {
                        Text("Send to iPhone or iPad").platterLabelColor()
                    }
                    .accessibilityIdentifier(AccessibilityID.settingsSendToDevice)
                }
                Button {
                    services.phonePage.disconnectPhones()
                } label: {
                    Text("Disconnect Phones").platterLabelColor()
                }
                .accessibilityIdentifier(AccessibilityID.settingsDisconnectPhones)
            }
        } footer: {
            VStack(alignment: .leading, spacing: 12) {
                Text(
                    "Change settings and read comments and live chat on a phone in the same network, while SmartTube is open. Anyone with the code can use the page. Disconnect Phones makes a new code."
                )
                if offersDevicePrompt {
                    Text(
                        "Send to iPhone or iPad shows a notification on a device near your Apple TV. Apple calls this signing in, but you aren't signed in to anything. Your Apple TV waits until you tap Done or Open in Brave on the page. After Open in Brave it briefly says that signing in failed, but the page still works."
                    )
                }
            }
        }
    }
}

// MARK: - The code

/// The QR code, or why there is none.
struct PhoneCode: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        if let url = services.phonePage.url {
            QRCodePlate(content: url)
                .accessibilityElement()
                .accessibilityLabel("QR Code")
                .accessibilityIdentifier(AccessibilityID.phoneCode)
        } else if services.settings.settings.phonePageEnabled, services.phonePage.networkAddress != nil {
            ProgressView()
        } else if services.settings.settings.phonePageEnabled {
            Text("Connect your Apple TV to your network to show the QR code.")
                .multilineTextAlignment(.center)
        }
    }
}

// MARK: - In the player

/// From the transport bar's button: pops up above it, as the Quality menu does, and leaves the
/// video uncovered. Back closes it.
struct PhoneCodePopover: View {
    /// The button's frame in the player's coordinates; nil puts the panel at the bottom right.
    let anchor: CGRect?
    let close: @MainActor () -> Void

    private static let width: CGFloat = 400
    /// The bottom right of the title-safe area, for when there is no button to go above.
    private static let safeInset: CGFloat = 80
    /// Between the button and the panel.
    private static let gap: CGFloat = 24

    var body: some View {
        GeometryReader { screen in
            panel
                .padding(.trailing, trailingInset(in: screen.size))
                .padding(.bottom, anchor.map { screen.size.height - $0.minY + Self.gap } ?? Self.safeInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .ignoresSafeArea()
    }

    private var panel: some View {
        VStack(spacing: 20) {
            Text("Open on Phone")
                .font(.headline)
            PhoneCode()
            Text("Scan the code to read comments and change settings on your phone.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(width: Self.width)
        .glassPanel()
        // Takes focus, without which Back would go to the player instead of closing the panel.
        .focusable()
        .onExitCommand(perform: close)
    }

    /// Centred over the button, but not past the title-safe area.
    private func trailingInset(in screen: CGSize) -> CGFloat {
        guard let anchor else { return Self.safeInset }
        let panelWidth = Self.width + 2 * TVCornerRadius.panelPadding
        return max(Self.safeInset, screen.width - anchor.midX - panelWidth / 2)
    }
}
