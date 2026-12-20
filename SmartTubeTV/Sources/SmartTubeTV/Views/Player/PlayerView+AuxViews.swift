import AVFoundation
import AVKit
import SmartTubeCore
import SwiftUI
import UIKit

// MARK: - Self-contained auxiliary views used by PlayerView

// MARK: - StatsForNerdsOverlay

struct StatsForNerdsOverlay: View {
    let snapshot: StatsForNerdsSnapshot
    /// What the load did so far (`PlaybackViewModel.timelineLines`); the last ones are shown.
    let steps: [String]

    private static let shownSteps = 8
    private static let contentWidth: CGFloat = 680
    /// The glass included: what the player's title keeps clear of.
    static let panelWidth = contentWidth + 2 * TVCornerRadius.panelPadding

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            row("Video ID", snapshot.videoId)
            row(
                "Resolution",
                snapshot.fps > 0
                    ? "\(snapshot.displayResolution) @ \(snapshot.fps) fps"
                    : snapshot.displayResolution)
            if !snapshot.pendingQualityLabel.isEmpty {
                identifiedRow(
                    "Selected", snapshot.pendingQualityLabel,
                    valueId: "stats.selectedQuality")
            }
            row("Codec", snapshot.codec)
            row("Stream", snapshot.videoStream.isEmpty ? "—" : snapshot.videoStream)
            if !snapshot.audio.isEmpty { row("Audio", snapshot.audio) }
            row("Nominal Bitrate", snapshot.nominalBitrate)
            row("Connection Speed", snapshot.observedBitrate)
            row("Dropped Frames", "\(snapshot.droppedFrames)")
            row("Stalls", "\(snapshot.stalls)")
            Divider().padding(.vertical, 2)
            row("TTP (low-q)", snapshot.timeToPlayMs > 0 ? "\(snapshot.timeToPlayMs) ms" : "—")
            row("TTP (hi-q)", snapshot.timeToHighQualityMs > 0 ? "\(snapshot.timeToHighQualityMs) ms" : "—")
            row("Stream Type", snapshot.streamType.isEmpty ? "—" : snapshot.streamType)
            if !snapshot.blockedNetworkRoute.isEmpty {
                row("Blocked Network", snapshot.blockedNetworkRoute)
            }
            row("Cache", snapshot.cacheStatus.isEmpty ? "—" : snapshot.cacheStatus)
            smallRow("Stream URL", snapshot.streamURL.isEmpty ? "—" : snapshot.streamURL)
            Divider().padding(.vertical, 2)
            ForEach(Array(steps.suffix(Self.shownSteps).enumerated()), id: \.offset) { _, step in
                Text(step)
                    .foregroundStyle(.secondary)
                    .font(.system(.caption2, design: .monospaced))
                    .lineLimit(1)
            }
            Text("Press Back to hide")
                .foregroundStyle(.tertiary)
                .font(.system(.caption2, design: .monospaced))
                .padding(.top, 4)
        }
        .frame(width: Self.contentWidth, alignment: .leading)
        .glassPanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.playerStatsForNerds)
        .padding(TVNativeControlsOverlay.titleSafeInsets)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        // Title-safe insets from the screen's edges, not from the safe area.
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func row(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(key)
                .foregroundStyle(.secondary)
                .frame(minWidth: 130, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .foregroundStyle(.primary)
        }
        .font(.system(.caption, design: .monospaced))
    }

    private func smallRow(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(key)
                .foregroundStyle(.secondary)
                .frame(minWidth: 130, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .foregroundStyle(.secondary)
        }
        .font(.system(.caption2, design: .monospaced))
    }

    /// Like `row`, plus an accessibility identifier so XCUITest can find the value.
    private func identifiedRow(_ key: String, _ value: String, valueId: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(key)
                .foregroundStyle(.secondary)
                .frame(minWidth: 130, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .foregroundStyle(.primary)
                .accessibilityIdentifier(valueId)
        }
        .font(.system(.caption, design: .monospaced))
    }
}
