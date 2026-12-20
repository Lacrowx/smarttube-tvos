import SmartTubeCore
import SwiftUI

/// Settings → Playback Check. The YouTube part runs only from its button (every request from a
/// refused network can extend the refusal) and stops when the page goes away.
struct PlaybackCheckSections: View {
    @Environment(\.innerTubeAPI) private var api
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @State private var model = PlaybackCheckModel()

    var body: some View {
        @Bindable var store = store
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
                        model.network == .idle ? "Check YouTube" : "Check Again", systemImage: AppSymbol.playbackCheck
                    )
                    .platterLabelColor()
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
        Section {
            Toggle("Record YouTube Answers", isOn: $store.settings.recordsYouTubeAnswers)
                .accessibilityIdentifier(AccessibilityID.settingsRecordAnswers)
        } header: {
            Text("Troubleshooting")
        } footer: {
            Text(
                "Keeps everything YouTube sends, to find out why something went wrong. Broken answers are always kept. Recordings stay on this Apple TV and show what you watched."
            )
        }
    }

    private func run() {
        model.runNetworkCheck(api: api, signedIn: auth.accessToken != nil)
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
                LabeledContent {
                    HStack(spacing: 12) {
                        Text(finding.value)
                        if let symbol {
                            Image(systemName: symbol).foregroundStyle(color)
                        }
                    }
                } label: {
                    Text(LocalizedStringKey(finding.title)).platterLabelColor()
                }
                if let detail = finding.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .platterLabelColor()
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
