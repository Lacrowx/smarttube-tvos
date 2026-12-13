#if DEBUG
import AVFoundation
import Foundation

// MARK: - PlaybackDiagnosticsDump
//
// Debug-only: with `--debug-dump-playback`, writes what AVPlayer reports about the current item
// (status, error log with HTTP status per request, access log) plus the view model's route and
// formats to Library/Caches/playback-dump.txt, `delay` after the player screen opens.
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
            lines.append("error=\(vm.error.map { String(describing: $0) } ?? "nil")")
            let player = vm.player
            lines.append(
                "rate=\(player.rate) timeControl=\(player.timeControlStatus.rawValue) waiting=\(player.reasonForWaitingToPlay?.rawValue ?? "nil") time=\(player.currentTime().seconds)"
            )
            if let item = player.currentItem {
                lines.append(
                    "item status=\(item.status.rawValue) error=\(item.error.map { String(describing: $0) } ?? "nil")")
                lines.append("item asset=\((item.asset as? AVURLAsset)?.url.absoluteString.prefix(80) ?? "?")")
                for event in item.errorLog()?.events ?? [] {
                    let uri =
                        event.uri.map { u -> String in
                            let comps = URLComponents(string: u)
                            let itag = comps?.queryItems?.first { $0.name == "itag" }?.value ?? "-"
                            return "\(comps?.host ?? "?")\(comps?.path.prefix(40) ?? "") itag=\(itag)"
                        } ?? "nil"
                    lines.append(
                        "errorLog: status=\(event.errorStatusCode) domain=\(event.errorDomain) comment=\(event.errorComment ?? "") uri=\(uri)"
                    )
                }
                for event in item.accessLog()?.events ?? [] {
                    lines.append(
                        "accessLog: indicated=\(Int(event.indicatedBitrate)) observed=\(Int(event.observedBitrate)) segments=\(event.numberOfMediaRequests) stalls=\(event.numberOfStalls) bytes=\(event.numberOfBytesTransferred) uri=\(event.uri?.prefix(60) ?? "nil")"
                    )
                }
            } else {
                lines.append("no current item")
            }
            let text = lines.joined(separator: "\n") + "\n"
            if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
                try? text.write(
                    to: caches.appendingPathComponent("playback-dump.txt"), atomically: true, encoding: .utf8)
            }
        }
    }
}
#endif
