#if DEBUG
import AVFoundation
import Foundation

// MARK: - PlaybackDiagnosticsDump
//
// Debug-only: with `--debug-dump-playback`, writes what AVPlayer reports about the current item
// (status, error log with HTTP status per request, access log) plus the view model's route and
// formats and the load's timeline to Library/Caches/playback-dump.txt, `delay` after the player screen opens.
@MainActor
enum PlaybackDiagnosticsDump {
    static var isRequested: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--debug-dump-playback")
        #else
        false
        #endif
    }

    static func schedule(vm: PlaybackViewModel, delay: Duration = .seconds(25)) {
        guard isRequested else { return }
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            var lines = ["playback dump — \(Date())"]
            lines.append("video=\(vm.currentVideo?.id ?? "nil") route=\(String(describing: vm.blockedNetworkRoute))")
            lines.append("formats=\(vm.availableFormats.map(\.qualityLabel))")
            lines.append("error=\(vm.error?.logDescription ?? "nil")")
            let player = vm.player
            lines.append(
                "rate=\(player.rate) timeControl=\(player.timeControlStatus.rawValue) waiting=\(player.reasonForWaitingToPlay?.rawValue ?? "nil") time=\(player.currentTime().seconds)"
            )
            let session = AVAudioSession.sharedInstance()
            lines.append(
                "audio muted=\(player.isMuted) volume=\(player.volume) sessionVolume=\(session.outputVolume) category=\(session.category.rawValue) outputs=\(session.currentRoute.outputs.map { "\($0.portType.rawValue):\($0.portName)" })"
            )
            if let item = player.currentItem {
                lines.append(
                    "item status=\(item.status.rawValue) error=\(item.error?.logDescription ?? "nil")")
                lines.append(
                    "item tracks=\(item.tracks.map { "\($0.assetTrack?.mediaType.rawValue ?? "?"):\($0.isEnabled)" }) audioMix=\(item.audioMix != nil)"
                )
                lines.append("item asset=\((item.asset as? AVURLAsset)?.url.logDescription ?? "?")")
                for event in item.errorLog()?.events ?? [] {
                    let uri = event.uri.flatMap { URL(string: $0) }?.logDescription ?? "nil"
                    lines.append(
                        "errorLog: status=\(event.errorStatusCode) domain=\(event.errorDomain) comment=\(event.errorComment ?? "") uri=\(uri)"
                    )
                }
                for event in item.accessLog()?.events ?? [] {
                    lines.append(
                        "accessLog: indicated=\(event.indicatedBitrate) observed=\(event.observedBitrate) segments=\(event.numberOfMediaRequests) stalls=\(event.numberOfStalls) bytes=\(event.numberOfBytesTransferred) uri=\(event.uri.flatMap { URL(string: $0) }?.logDescription ?? "nil")"
                    )
                }
            } else {
                lines.append("no current item")
            }
            lines += vm.timelineLines
            let text = lines.joined(separator: "\n") + "\n"
            if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
                try? text.write(
                    to: caches.appendingPathComponent("playback-dump.txt"), atomically: true, encoding: .utf8)
            }
        }
    }
}
#endif
