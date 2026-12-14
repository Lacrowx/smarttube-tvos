import SmartTubeCore
import SwiftUI

/// Settings → Playback Check. The YouTube part runs when the page opens and on request.
struct PlaybackCheckSections: View {
    @Environment(\.innerTubeAPI) private var api
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @State private var model = PlaybackCheckModel()

    var body: some View {
        Section {
            ForEach(model.deviceFindings(codecSetting: store.settings.tvVideoCodec)) { FindingRow(finding: $0) }
        } header: {
            Text("This Apple TV")
        }
        Section {
            Button {
                run()
            } label: {
                LabeledContent {
                    if model.network == .running { ProgressView() }
                } label: {
                    Label(
                        model.network == .idle ? "Check YouTube" : "Check Again", systemImage: AppSymbol.playbackCheck)
                }
            }
            .disabled(model.network == .running)
            .accessibilityIdentifier(AccessibilityID.settingsRunPlaybackCheck)
            if case .done(let findings) = model.network {
                ForEach(findings) { FindingRow(finding: $0) }
            }
        } header: {
            Text("YouTube on This Network")
        }
        .task { if model.network == .idle { run() } }
    }

    private func run() {
        let signedIn = auth.accessToken != nil
        Task { await model.runNetworkCheck(api: api, signedIn: signedIn) }
    }
}

/// One finding: its value with a status symbol, and what it means underneath. A button that
/// does nothing, so the row shows focus and the list scrolls to it like other Settings rows.
private struct FindingRow: View {
    let finding: PlaybackCheck.Finding

    var body: some View {
        Button {
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent(finding.title) {
                    HStack(spacing: 12) {
                        Text(finding.value)
                        if let symbol {
                            Image(systemName: symbol).foregroundStyle(color)
                        }
                    }
                }
                if let detail = finding.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.settingsPlaybackCheckFinding(finding.title))
    }

    private var symbol: String? {
        switch finding.status {
        case .info: nil
        case .ok: AppSymbol.checkPassed
        case .notice: AppSymbol.warning
        case .problem: AppSymbol.checkFailed
        case .notChecked: AppSymbol.checkSkipped
        }
    }

    private var color: Color {
        switch finding.status {
        case .info: .secondary
        case .ok: .green
        case .notice: .yellow
        case .problem: .red
        case .notChecked: .secondary
        }
    }
}
