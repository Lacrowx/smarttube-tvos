import AVFoundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

/// A client's separate video and audio files, composed into one item.
struct CompositionRoute: StreamRoute {
    let attempt: StreamAttempt
    let info: PlayerInfo
    let video: URL
    let audio: URL

    var route: PlaybackRoute { PlaybackRoute(.attempt(attempt)) }

    func prepare(for load: PlaybackSession, in context: RouteContext) async throws -> PreparedStream {
        let profile = attempt.profile
        // The files are signed for the client that answered: fetch them with its user agent.
        let server = await context.streamServer(for: video, headers: StreamHeaders(userAgent: profile.userAgent))
        let files = CompositionFiles(video: video, audio: audio, userAgent: profile.userAgent, server: server)
        load.logStep("[\(attempt)] composing \(files.logDescription)")
        if video.absoluteString.contains("rqh=1") || video.absoluteString.contains("/rqh/1") {
            guard profile.exemptFromRqh else { throw StreamUnavailable("rqh=1, and \(profile.name) is not exempt") }
            try await checkFirstBytes(of: files, in: context.environment)
        }
        // Exempt clients get a shorter timeout: their probe passes but the track load can stall;
        // fast files load in ~0.4 s.
        let timeout =
            profile.exemptFromRqh
            ? PlaybackTuning.rqhExemptTrackLoadTimeout : PlaybackTuning.compositionTrackLoadTimeout
        let composition = try await files.composition(timeout: timeout, in: context.environment)
        return PreparedStream(
            item: AVPlayerItem(asset: composition), route: route, info: info, url: video,
            formats: load.quality.richerMenu(PlaybackQualityManager.deduplicatedVideoFormats(info.formats)),
            helper: server)
    }

    /// Throws unless the CDN delivers the start of an rqh=1 video file, where its track list is. It
    /// answers small ranges but stalls larger reads; a stall times out at `rqhProbeTimeout` and predicts
    /// a stalled track load.
    private func checkFirstBytes(of files: CompositionFiles, in environment: PlaybackEnvironment) async throws {
        var request = URLRequest(url: files.video, timeoutInterval: PlaybackTuning.rqhProbeTimeout / .seconds(1))
        request.setHeaders(StreamHeaders(userAgent: files.userAgent))
        request.setValue("bytes=0-131071", forHTTPHeaderField: "Range")
        let connections: MediaConnections = files.server == nil ? .probe : .ipv4
        let response = try? await environment.http.data(for: request, over: connections).1
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw StreamUnavailable("rqh=1 probe: no answer in time")
        }
        guard status != 403, status != 401 else { throw StreamUnavailable("rqh=1 probe: HTTP \(status)") }
        playerLog.notice("[\(attempt)] rqh=1 probe: HTTP \(status) — proceeding")
    }
}
