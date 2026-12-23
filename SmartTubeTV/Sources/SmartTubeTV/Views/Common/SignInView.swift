import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

// MARK: - SignInView
//
// Google Device Authorization Grant sign-in UI (mirrors Android's equivalent).
// No browser redirect — the user enters a short code at youtube.com/activate.

public struct SignInView: View {
    @Environment(AuthService.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var showError = false
    /// Without a button on the screen, the activation code takes focus once it's shown.
    @FocusState private var codeFocused: Bool
    @State private var devicePrompt = DevicePrompt()

    public init() {}

    public var body: some View {
        tvBody
    }

    /// Back closes the screen, which cancels the sign-in (`onDisappear`).
    private var tvBody: some View {
        Group {
            if let info = auth.pendingActivation {
                tvActivationView(info: info)
            } else {
                tvLoadingView
            }
        }
        // A sheet is as large as its content, which is the spinner first.
        .frame(width: 1560, height: 860)
        .alert("Sign-In Failed", isPresented: $showError, presenting: auth.error) { _ in
            Button("Try Again") { Task { await auth.beginSignIn() } }
            // The failed sign-in left no code to show, only a spinner with nothing to press.
            Button("Cancel", role: .cancel) {
                auth.error = nil
                dismiss()
            }
        } message: { err in
            Text(err.localizedDescription)
        }
        .onChange(of: auth.error == nil ? 0 : 1) { _, hasError in
            if hasError == 1 { showError = true }
        }
        .task { await auth.beginSignIn() }
        .onDisappear { auth.cancelSignIn() }
        // Not `isSignedIn`, which stays true for a user who signs in again.
        .onChange(of: auth.accountGeneration) {
            if auth.isSignedIn {
                dismiss()
            } else {
                // The old sign-in ended meanwhile, and the code with it.
                Task { await auth.beginSignIn() }
            }
        }
        .onChange(of: auth.pendingActivation?.userCode) { _, code in
            if code != nil { codeFocused = true }
        }
    }

    private var tvLoadingView: some View {
        VStack(spacing: 24) {
            ProgressView().controlSize(.large)
            Text("Connecting to Google…")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var activationHeading: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: AppSymbol.tvMediabox)
                .font(.system(size: 56))

            Text("Sign in to SmartTube")
                .font(.largeTitle).fontWeight(.bold)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text("On any device, open the link below and enter the code.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tvActivationView(info: AuthService.ActivationInfo) -> some View {
        HStack(alignment: .center, spacing: 80) {
            VStack(alignment: .leading, spacing: 32) {
                activationHeading

                VStack(alignment: .leading, spacing: 8) {
                    Text("Go to:")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text(info.verificationURL.absoluteString)
                        .font(.title3).fontWeight(.semibold)
                }

                Text(info.userCode)
                    .font(.system(size: 56, weight: .bold, design: .monospaced))
                    .tracking(10)
                    .padding(.vertical, 20)
                    .padding(.horizontal, 32)
                    .focusPlatter(isFocused: codeFocused)
                    .focusable(!DevicePrompt.isAvailable)
                    .focused($codeFocused)
                    .accessibilityIdentifier("signIn.userCode")

                CountdownView(expiresAt: info.expiresAt) {
                    Task { await auth.beginSignIn() }
                }

                HStack(spacing: 12) {
                    ProgressView()
                    Text("Waiting for authorisation…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 16) {
                QRCodePlate(content: info.approvalURL.absoluteString)

                Text("Scan to open activation page")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                if DevicePrompt.isAvailable {
                    Button("Sign in with iPhone or iPad") { devicePrompt.open(info.approvalURL) }
                        .padding(.top, 32)

                    Text(
                        "Close the page on your device when you're done. Your Apple TV then says that signing in failed, but you're signed in."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 600)
                }
            }
        }
        .padding(60)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - QRCodePlate

/// A QR code to scan from the couch: on a white plate, which a phone's camera needs around the
/// code to read it, whatever the theme.
struct QRCodePlate: View {
    let content: String

    var body: some View {
        QRCodeView(content: content)
            .frame(width: 280, height: 280)
            .padding(16)
            .background(.white, in: .rect(cornerRadius: TVCornerRadius.row))
    }
}

// MARK: - QRCodeView

struct QRCodeView: View {
    let content: String

    var body: some View {
        if let img = makeQRImage() {
            GeometryReader { geo in
                img
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        } else {
            Image(systemName: AppSymbol.qrcode)
                .resizable()
                .scaledToFit()
                .foregroundStyle(.secondary)
        }
    }

    private func makeQRImage() -> Image? {
        let filter = CIFilter.qrCodeGenerator()
        filter.correctionLevel = "M"
        guard let data = content.data(using: .utf8) else { return nil }
        filter.message = data

        guard let ciImage = filter.outputImage else { return nil }

        // Scale up so the QR is crisp at any display size
        let scale = CGAffineTransform(scaleX: 10, y: 10)
        let scaled = ciImage.transformed(by: scale)

        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }

        let uiImage = UIImage(cgImage: cgImage)
        return Image(uiImage: uiImage)
    }
}

// MARK: - CountdownView

private struct CountdownView: View {
    let expiresAt: Date
    let onExpired: () -> Void

    @State private var remaining: TimeInterval = 0

    var body: some View {
        Group {
            if remaining > 0 {
                Label(timeString, systemImage: AppSymbol.clock)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Code expired")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .task {
            remaining = max(0, expiresAt.timeIntervalSinceNow)
            while remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                remaining = max(0, expiresAt.timeIntervalSinceNow)
            }
            // Give an in-flight poll (e.g. fired by handleForeground on app return)
            // a few seconds to complete before creating a new device code.
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            onExpired()
        }
    }

    private var timeString: String {
        let mins = Int(remaining) / 60
        let secs = Int(remaining) % 60
        let fmt = String(localized: "Code expires in %d:%02d")
        return String(format: fmt, mins, secs)
    }
}
