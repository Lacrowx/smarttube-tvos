import SmartTubeCore
import SwiftUI

extension PhoneCodePlacement {
    var title: LocalizedStringResource {
        switch self {
        case .controls: "Button in the Controls"
        case .corner: "In a Corner Until a Phone Connects"
        }
    }
}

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
                SettingsPicker(
                    "QR Code While Watching", selection: $store.settings.phoneCodePlacement,
                    options: PhoneCodePlacement.allCases
                ) { Text($0.title) }
                .accessibilityIdentifier(AccessibilityID.settingsPhoneCodePlacement)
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

/// From the transport bar's button. Back closes it, as does Done.
struct PhoneCodeSheet: View {
    let close: @MainActor () -> Void

    var body: some View {
        VStack(spacing: 32) {
            Text("Open on Phone")
                .font(.title2.weight(.semibold))
            PhoneCode()
            Text("Scan the code to read comments and change settings on your phone.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Done", action: close)
        }
        .padding(50)
        .frame(width: 900)
        .onExitCommand(perform: close)
    }
}

/// Small in a corner of the video, until the first phone has opened the page.
struct PhoneCornerCode: View {
    let url: String
    static let size: CGFloat = 180

    var body: some View {
        QRCodeView(content: url)
            .frame(width: Self.size, height: Self.size)
            .padding(12)
            .background(.white, in: .rect(cornerRadius: TVCornerRadius.thumbnail))
            .accessibilityElement()
            .accessibilityLabel("QR Code")
            .accessibilityIdentifier(AccessibilityID.phoneCode)
    }
}

extension AppServices {
    /// What the corner's code holds; nil while there is none to show.
    var cornerPhoneCode: String? {
        guard settings.settings.phoneCodePlacement == .corner, !phonePage.hasConnectedPhone else { return nil }
        return phonePage.url
    }
}
