import SmartTubeCore
import SwiftUI

// MARK: - SettingsPINLockView (#126)
//
// Shown in place of the settings Form while a PIN is set and this visit isn't unlocked.

struct SettingsPINLockView: View {
    let expectedHash: String
    let onUnlock: () -> Void

    @State private var errorMessage: String?

    var body: some View {
        PINKeypadView(
            title: "Settings Locked",
            subtitle: "Enter PIN to continue",
            errorMessage: errorMessage
        ) { pin in
            if SettingsPINHasher.hash(pin) == expectedHash {
                errorMessage = nil
                onUnlock()
            } else {
                errorMessage = String(localized: "Incorrect PIN")
            }
        }
        .accessibilityIdentifier("settingsPINLock")
    }
}
