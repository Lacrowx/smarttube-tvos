import SmartTubeCore
import SwiftUI

// MARK: - TVUpdateView

/// A new release: what changed on the right, what to do about it on the left.
struct TVUpdateView: View {
    let update: AppUpdate
    @Environment(AppUpdateModel.self) private var model
    @State private var address = ""

    var body: some View {
        HStack(alignment: .top, spacing: 100) {
            VStack(alignment: .leading, spacing: 48) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("SmartTube \(update.version)")
                        .font(.title2.weight(.bold))
                        .accessibilityIdentifier(AccessibilityID.updateTitle)
                    Text("You have \(model.installedVersion)")
                        .foregroundStyle(.secondary)
                }
                actions
            }
            // As tall as the changes, so Left reaches the buttons from any of them.
            .frame(width: 560, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .focusSection()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .focusSection()
        }
        .padding(.top, 60)
        .presentationBackground(.thickMaterial)
        .onAppear { address = model.addressPrefix }
    }

    // MARK: - Left: actions

    @ViewBuilder private var actions: some View {
        switch model.step {
        case .offer:
            buttons(install: "Install Update", skippable: true)
        case .searching:
            HStack(spacing: 24) {
                ProgressView()
                Text("Looking for atvloadly…")
            }
            laterButton
        case .installing:
            HStack(spacing: 24) {
                ProgressView()
                Text("Installing…")
            }
            Text(
                "SmartTube closes in a few seconds, so that the Apple TV can install the update. Open it again a few seconds later."
            )
            .foregroundStyle(.secondary)
            Text("If you keep watching, the update is installed when you close SmartTube.")
                .foregroundStyle(.secondary)
            Button("Keep Watching") { model.presented = nil }
                .secondaryActionButtonStyle()
        case .setUp:
            buttons(install: "Search Again", skippable: false)
        case .failed(let message):
            Label(message, systemImage: AppSymbol.warning)
                .lineLimit(8)
            buttons(install: "Try Again", skippable: false)
        }
    }

    private func buttons(install title: LocalizedStringKey, skippable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            Button(title) { Task { await model.install(update) } }
                .primaryActionButtonStyle()
                .accessibilityIdentifier(AccessibilityID.updateInstall)
            laterButton
            if skippable {
                Button("Skip This Version") { model.skip(update) }
                    .secondaryActionButtonStyle()
            }
        }
    }

    private var laterButton: some View {
        Button("Later") { model.presented = nil }
            .secondaryActionButtonStyle()
    }

    // MARK: - Right: changes or set-up

    @ViewBuilder private var detail: some View {
        if case .setUp(let reason) = model.step {
            setUp(reason)
        } else {
            changes
        }
    }

    /// The summary and every change can take the focus, so the remote can scroll a long list.
    private var changes: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if let summary = update.summary { TVUpdateChangeRow(text: summary) }
                ForEach(update.sections, id: \.title) { section in
                    Text(section.title)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .padding(.top, 24)
                    ForEach(section.changes, id: \.self) { TVUpdateChangeRow(text: $0) }
                }
            }
        }
    }

    private func setUp(_ reason: AppUpdateModel.SetUpReason) -> some View {
        VStack(alignment: .leading, spacing: 60) {
            HStack(alignment: .top, spacing: 60) {
                QRCodeView(content: codeContent(reason))
                    .frame(width: 280, height: 280)
                    .padding(16)
                    .background(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                VStack(alignment: .leading, spacing: 20) {
                    setUpText(reason)
                }
            }
            VStack(alignment: .leading, spacing: 20) {
                Text("atvloadly’s address")
                    .font(.headline)
                HStack(spacing: 40) {
                    TextField("192.168.1.5", text: $address)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier(AccessibilityID.updateAddress)
                        .onSubmit(connect)
                    Button("Connect", action: connect)
                        .disabled(ATVLoadlyClient.address(from: address) == nil)
                }
            }
        }
    }

    private func connect() {
        guard ATVLoadlyClient.address(from: address) != nil else { return }
        Task { await model.install(update, typedAddress: address) }
    }

    private func codeContent(_ reason: AppUpdateModel.SetUpReason) -> String {
        switch reason {
        case .notFound, .noAnswer: ProjectLinks.updateGuide
        case .notInstalledByIt(let server): server.absoluteString
        }
    }

    @ViewBuilder private func setUpText(_ reason: AppUpdateModel.SetUpReason) -> some View {
        switch reason {
        case .notFound:
            Text("Updates are installed by atvloadly, a free app for a Mac, PC or home server.")
            Text("Scan the code with your phone to set it up.")
            Text(
                "Already running it? On a Mac or PC, click its menu bar or tray icon, turn on “Allow LAN Access” under Settings, restart it, then search again."
            )
            .foregroundStyle(.secondary)
        case .noAnswer(let address):
            Text("atvloadly doesn't answer at \(address).")
            Text(
                "Check that it is running. On a Mac or PC, click its menu bar or tray icon, turn on “Allow LAN Access” under Settings and restart it."
            )
            .foregroundStyle(.secondary)
        case .notInstalledByIt(let server):
            Text("atvloadly is running, but SmartTube wasn't installed with it.")
            Text("Scan the code to open it on your phone, and install SmartTube from this GitHub source once:")
            Text(ProjectLinks.repository)
                .font(.title3.monospaced())
            Text(server.absoluteString)
                .foregroundStyle(.secondary)
        }
    }
}

private struct TVUpdateChangeRow: View {
    let text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        Text(text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .background(.primary.opacity(isFocused ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 16))
            .focusable()
            .focused($isFocused)
    }
}

// MARK: - Settings

/// Settings → About: Check for Updates and the channel.
struct TVUpdatesSection: View {
    @Environment(AppUpdateModel.self) private var model

    var body: some View {
        Section {
            TVUpdateCheckRow()
            SettingsPicker(
                "Update Channel",
                selection: Binding(get: { model.channel }, set: { channel in Task { await model.choose(channel) } }),
                options: UpdateChannel.allCases
            ) { channel in
                switch channel {
                case .stable: Text("Stable")
                case .beta: Text("Beta")
                }
            }
        } footer: {
            Text(
                "Beta gets new features sooner and may have more bugs. Going back to Stable keeps the beta until a newer release comes out."
            )
        }
    }
}

private struct TVUpdateCheckRow: View {
    @Environment(AppUpdateModel.self) private var model

    var body: some View {
        Button {
            Task { await model.checkNow() }
        } label: {
            LabeledContent {
                switch model.lastCheck {
                case .idle: EmptyView()
                case .checking: ProgressView()
                case .upToDate: Text("Up to date")
                case .failed: Text("GitHub can't be reached")
                }
            } label: {
                Label("Check for Updates", systemImage: AppSymbol.update)
            }
        }
        .accessibilityIdentifier(AccessibilityID.settingsCheckForUpdates)
    }
}

// MARK: - After an update

/// Looks and moves like the player's end cards.
private struct TVUpdatedPill: View {
    let version: String

    var body: some View {
        HStack(spacing: 20) {
            Image(systemName: AppSymbol.checkPassed)
                .font(.title3)
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 4) {
                Text("Update installed")
                    .font(.callout.weight(.semibold))
                Text("SmartTube \(version)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 34))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.updateInstalled)
    }
}

// MARK: - Root

extension View {
    /// Checks for a new release and shows it, over the app but never over something else that
    /// is on screen, such as a video.
    func tvAppUpdates() -> some View { modifier(TVAppUpdates()) }
}

private struct TVAppUpdates: ViewModifier {
    @State private var model = AppUpdateModel(installedVersion: installedVersion)
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                if let version = model.updatedVersion {
                    TVUpdatedPill(version: version)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                        .task {
                            try? await Task.sleep(for: .seconds(5))
                            model.updatedVersion = nil
                        }
                }
            }
            .animation(.spring(duration: 0.5, bounce: 0.25), value: model.updatedVersion)
            .fullScreenCover(item: $model.presented) { TVUpdateView(update: $0) }
            .environment(model)
            .onChange(of: scenePhase, initial: true) { _, phase in
                guard phase == .active, !isUITest else { return }
                Task {
                    model.announceUpdate()
                    await model.checkIfDue()
                    if nothingIsPresented { await model.showPending() }
                }
            }
    }

    private var isUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--uitesting") }
        #else
        false
        #endif
    }

    private var nothingIsPresented: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
            .allSatisfy { $0.presentedViewController == nil }
    }

    private static var installedVersion: String {
        #if DEBUG
        // Testing only: `--debug-installed-version=5.0` makes the latest release an update.
        let argument = "--debug-installed-version="
        if let version = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix(argument) }) {
            return String(version.dropFirst(argument.count))
        }
        #endif
        return Bundle.main.releaseVersion
    }
}
