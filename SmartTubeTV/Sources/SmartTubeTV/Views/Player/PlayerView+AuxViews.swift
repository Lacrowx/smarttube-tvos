import AVFoundation
import AVKit
import SmartTubeCore
import SwiftUI
import UIKit

// MARK: - Self-contained auxiliary views used by PlayerView
//
// Extracted from PlayerView.swift to keep that file under 1 000 lines.

// MARK: - StatsForNerdsOverlay

struct StatsForNerdsOverlay: View {
    let snapshot: StatsForNerdsSnapshot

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
            row("Nominal Bitrate", snapshot.nominalBitrate)
            row("Connection Speed", snapshot.observedBitrate)
            row("Dropped Frames", "\(snapshot.droppedFrames)")
            row("Stalls", "\(snapshot.stalls)")
            Divider().background(.white.opacity(0.2)).padding(.vertical, 2)
            row("TTP (low-q)", snapshot.timeToPlayMs > 0 ? "\(snapshot.timeToPlayMs) ms" : "—")
            row("TTP (hi-q)", snapshot.timeToHighQualityMs > 0 ? "\(snapshot.timeToHighQualityMs) ms" : "—")
            row("Stream Type", snapshot.streamType.isEmpty ? "—" : snapshot.streamType)
            if !snapshot.webSessionRoute.isEmpty {
                row("Web Session", snapshot.webSessionRoute)
            }
            row("Cache", snapshot.cacheStatus.isEmpty ? "—" : snapshot.cacheStatus)
            smallRow("Stream URL", snapshot.streamURL.isEmpty ? "—" : snapshot.streamURL)
            Divider().background(.white.opacity(0.2)).padding(.vertical, 2)
            row("Report ID", snapshot.reportID)
            Text("Two-finger tap to dismiss  ·  Quote Report ID when sending diagnostics")
                .foregroundStyle(.white.opacity(0.4))
                .font(.system(.caption2, design: .monospaced))
                .padding(.top, 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.black.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 20)
        .padding(.top, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func row(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(key)
                .foregroundStyle(.white.opacity(0.55))
                .frame(minWidth: 130, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .foregroundStyle(.white)
        }
        .font(.system(.caption, design: .monospaced))
    }

    private func smallRow(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(key)
                .foregroundStyle(.white.opacity(0.55))
                .frame(minWidth: 130, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .foregroundStyle(.white.opacity(0.8))
        }
        .font(.system(.caption2, design: .monospaced))
    }

    /// Like `row` but applies an accessibility identifier to the value text,
    /// allowing XCUITest to locate it directly by identifier.
    private func identifiedRow(_ key: String, _ value: String, valueId: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(key)
                .foregroundStyle(.white.opacity(0.55))
                .frame(minWidth: 130, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .foregroundStyle(.white)
                .accessibilityIdentifier(valueId)
        }
        .font(.system(.caption, design: .monospaced))
    }
}

// MARK: - RelatedVideosView

// MARK: - CommentRowView

// MARK: - AppSettings.VideoGravityMode → AVLayerVideoGravity mapping

extension AppSettings.VideoGravityMode {
    var avGravity: AVLayerVideoGravity {
        self == .fill ? .resizeAspectFill : .resizeAspect
    }
}

// MARK: - AirPlayRoutePickerView
