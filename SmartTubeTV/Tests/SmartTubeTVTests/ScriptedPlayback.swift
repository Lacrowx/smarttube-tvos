import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - A scripted `PlaybackEnvironment`: item statuses, time, stream servers and track loads

/// Lets a test stop a fake's answer at a named point and go on when it likes.
actor Gate {
    private var held: Set<String> = []
    private var arrived: Set<String> = []
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var arrivals: [String: [AsyncStream<Void>.Continuation]] = [:]

    func hold(_ key: String) { held.insert(key) }

    func release(_ key: String) {
        held.remove(key)
        for continuation in waiting.removeValue(forKey: key) ?? [] { continuation.resume() }
    }

    /// Returns once something has come to `key`, or the test is out of time.
    func arrival(at key: String) async {
        guard !arrived.contains(key) else { return }
        let (arrival, continuation) = AsyncStream.makeStream(of: Void.self)
        arrivals[key, default: []].append(continuation)
        for await _ in arrival {}
    }

    /// The fake's side: notes the arrival, and waits while `key` is held.
    func pass(_ key: String) async {
        arrived.insert(key)
        for continuation in arrivals.removeValue(forKey: key) ?? [] { continuation.finish() }
        if held.contains(key) { await withCheckedContinuation { waiting[key, default: []].append($0) } }
    }
}

/// Gives each new item the next outcome; items past the script never load.
final class ScriptedItemStatuses: ItemStatusSource, @unchecked Sendable {
    enum Outcome { case ready, failed, neverReady }

    private struct Entry {
        /// Kept, so that no later item gets its address.
        let item: AVPlayerItem
        var status: AVPlayerItem.Status
        var reports: [Int: @Sendable (AVPlayerItem.Status) -> Void] = [:]
    }

    private let lock = NSLock()
    private var script: [Outcome]
    private var entries: [Entry] = []
    private var nextObserver = 0
    private let gate = Gate()

    init(_ script: [Outcome]) { self.script = script }

    /// The items some route waited for, oldest first.
    var items: [AVPlayerItem] { lock.withLock { entries.map(\.item) } }

    /// Returns the `number`th item (from 1) once a route waits for it.
    func item(_ number: Int) async throws -> AVPlayerItem {
        await gate.arrival(at: "\(number)")
        return try #require(items.dropFirst(number - 1).first)
    }

    func status(of item: AVPlayerItem) -> AVPlayerItem.Status {
        lock.withLock { entries.first { $0.item === item }?.status ?? .unknown }
    }

    func observe(
        _ item: AVPlayerItem, report: @escaping @Sendable (AVPlayerItem.Status) -> Void
    ) -> @Sendable () -> Void {
        let (status, number, observer) = lock.withLock {
            nextObserver += 1
            let index = entries.firstIndex { $0.item === item } ?? add(item)
            entries[index].reports[nextObserver] = report
            return (entries[index].status, index + 1, nextObserver)
        }
        report(status)
        Task { [gate] in await gate.pass("\(number)") }
        return { [weak self] in
            guard let self else { return }
            lock.withLock { self.entries[number - 1].reports[observer] = nil }
        }
    }

    private func add(_ item: AVPlayerItem) -> Int {
        let status: AVPlayerItem.Status =
            switch script.isEmpty ? .neverReady : script.removeFirst() {
            case .ready: .readyToPlay
            case .failed: .failed
            case .neverReady: .unknown
            }
        entries.append(Entry(item: item, status: status))
        return entries.count - 1
    }

    /// `item` changes to `status` now.
    func report(_ status: AVPlayerItem.Status, for item: AVPlayerItem) {
        let reports = lock.withLock {
            guard let index = entries.firstIndex(where: { $0.item === item }) else {
                return [@Sendable (AVPlayerItem.Status) -> Void]()
            }
            entries[index].status = status
            return Array(entries[index].reports.values)
        }
        for report in reports { report(status) }
    }
}

/// A clock on which only the given waits pass, at once; every other one lasts until cancelled.
final class ScriptedClock: @unchecked Sendable {
    private let lock = NSLock()
    private let passing: Set<Duration>
    private var time = ContinuousClock.now

    init(passing: Set<Duration>) { self.passing = passing }

    var clock: PlaybackClock {
        PlaybackClock(now: { self.lock.withLock { self.time } }, sleep: { await self.sleep($0) })
    }

    func advance(by duration: Duration) { lock.withLock { time = time.advanced(by: duration) } }

    private func sleep(_ duration: Duration) async {
        guard !passing.contains(duration) else {
            advance(by: duration)
            return
        }
        let (forever, continuation) = AsyncStream.makeStream(of: Void.self)
        for await _ in forever {}
        continuation.finish()
    }
}

/// Answers by URL; everything else is a 404.
final class ScriptedMediaHTTP: MediaHTTP, @unchecked Sendable {
    struct Request: Equatable {
        let url: URL
        let range: String?
        let connections: MediaConnections
    }

    let gate = Gate()
    private let lock = NSLock()
    private var answers: [URL: (status: Int, body: Data)] = [:]
    private var received: [Request] = []
    private var receivedOverIPv4: [URLRequest] = []
    private var timeout: TimeInterval?
    private var breaksOff = false

    var requests: [Request] { lock.withLock { received } }
    var requestsOverIPv4: [URLRequest] { lock.withLock { receivedOverIPv4 } }

    /// How long the last streamed request may take.
    var lastTimeout: TimeInterval? { lock.withLock { timeout } }

    func answer(_ url: URL, status: Int, with body: Data) { lock.withLock { answers[url] = (status, body) } }

    /// The next streamed body loses its connection halfway.
    func breakOffNext() { lock.withLock { breaksOff = true } }

    func data(for request: URLRequest, over connections: MediaConnections) async throws -> (Data, URLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let range = request.value(forHTTPHeaderField: "Range")
        lock.withLock { received.append(Request(url: url, range: range, connections: connections)) }
        await gate.pass(url.absoluteString)
        let (status, body) = lock.withLock { answers[url] } ?? (404, Data())
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            throw URLError(.badServerResponse)
        }
        return (body, response)
    }

    func renewSABRConnection(overIPv4: Bool) {}

    /// Sends the body, or the part of it the request asks for, in two pieces.
    func stream(_ request: URLRequest, overIPv4: Bool) async throws -> StreamedResponse {
        guard let url = request.url else { throw URLError(.badURL) }
        lock.withLock {
            timeout = request.timeoutInterval
            if overIPv4 { receivedOverIPv4.append(request) }
            let range = request.value(forHTTPHeaderField: "Range")
            received.append(Request(url: url, range: range, connections: overIPv4 ? .ipv4 : .shared))
        }
        await gate.pass(url.absoluteString)
        var (status, body) = lock.withLock { answers[url] } ?? (404, Data())
        let type = ["mp4": "video/mp4", "m4a": "audio/mp4"][url.pathExtension] ?? "video/mp2t"
        var fields = ["Content-Type": type, "Accept-Ranges": "bytes"]
        if case .partial(let range) = ByteRange.resolve(
            request.value(forHTTPHeaderField: "Range"), length: body.count)
        {
            fields["Content-Range"] = "bytes \(range.lowerBound)-\(range.upperBound)/\(body.count)"
            body = Data(body[range])
        }
        fields["Content-Length"] = "\(body.count)"
        guard let head = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: fields) else {
            throw URLError(.badServerResponse)
        }
        let half = body.count / 2
        let breaksOff = lock.withLock {
            defer { self.breaksOff = false }
            return self.breaksOff
        }
        return StreamedResponse(
            head: head,
            body: AsyncThrowingStream { pieces in
                pieces.yield(body.prefix(half))
                if breaksOff { return pieces.finish(throwing: URLError(.networkConnectionLost)) }
                pieces.yield(body.suffix(from: body.startIndex + half))
                pieces.finish()
            })
    }
}

/// Loads the tracks for real, unless told to run out of time. The `n`th load is held at "tracks n".
final class ScriptedTracks: TrackSource, @unchecked Sendable {
    let gate = Gate()
    private let lock = NSLock()
    private var timesOut = false
    private var started = 0

    /// How many loads there were.
    var loads: Int { lock.withLock { started } }

    func timeOut() { lock.withLock { timesOut = true } }

    func load(
        video: AVURLAsset, audio: AVURLAsset, timeout: Duration, clock: PlaybackClock
    ) async -> LoadedTracks? {
        let number = lock.withLock {
            started += 1
            return started
        }
        await gate.pass("tracks \(number)")
        guard !lock.withLock({ timesOut }) else { return nil }
        return await LoadedTracks.load(video: video, audio: audio, timeout: timeout, clock: clock)
    }
}

// MARK: - The player on that environment

/// A muted player whose surroundings the test scripts.
@MainActor
final class ScriptedPlayer {
    let api = FakePlaybackAPI()
    let cache = FakePreloadCache()
    let statuses: ScriptedItemStatuses
    let clock: ScriptedClock
    let http = ScriptedMediaHTTP()
    let tracks = ScriptedTracks()
    let vm: PlaybackViewModel

    /// - Parameters:
    ///   - items: what becomes of the items, in the order they are put in the player.
    ///   - decoding: the codecs this device decodes besides H.264; the first is the Video Codec setting.
    ///   - passing: the waits that pass at once; by default the deadline of an item's status.
    ///   - audioChannels: how many channels the audio output plays.
    ///   - allowsHDR: whether the TV shows HDR.
    ///   - displayHeight: the lines of the TV's picture.
    ///   - displaySwitch: whether the TV still switches its mode.
    ///   - http: what answers instead of the player's own `http`.
    init(
        items: [ScriptedItemStatuses.Outcome], decoding: [AppSettings.TVVideoCodec] = [],
        passing: Set<Duration> = [PlaybackTuning.itemStatusTimeout], audioChannels: Int = 2,
        allowsHDR: Bool = false, displayHeight: Int = 2160,
        displaySwitch: DisplaySwitch = DisplaySwitch(isPending: { _ in false }),
        http: (any MediaHTTP)? = nil
    ) {
        statuses = ScriptedItemStatuses(items)
        clock = ScriptedClock(passing: passing)
        vm = PlaybackFixtures.player(
            api: api, cache: cache,
            environment: PlaybackEnvironment(
                itemStatuses: statuses, clock: clock.clock, http: http ?? self.http,
                decoders: VideoDecoders(vp9: { decoding.contains(.vp9) }, av1: { decoding.contains(.av1) }),
                tracks: tracks, audioOutput: AudioOutput(channels: { audioChannels }), allowsHDR: { allowsHDR },
                displayHeight: { displayHeight }, displaySwitch: displaySwitch,
                playerScript: { ScriptedMedia.playerScript }))
        vm.settings.tvVideoCodec = decoding.first ?? .h264
        vm.player.isMuted = true
    }

    /// `currentTime` stays what the test sets, although the item plays on. Call it before the load.
    func stopTimeUpdates() {
        guard let observer = vm.timeObserver else { return }
        vm.player.removeTimeObserver(observer)
        vm.timeObserver = nil
    }

    /// The fallback sources' requests, in the cascade's order.
    static func cascade(_ videoId: String) -> [String] {
        ["VisionOS", "iOSGoogleApp", "iOSProducer", "AndroidVR", "iOS", "Android"].map { "\($0) \(videoId)" }
    }

    /// The requests for `videoId`, without those of the second loading phase.
    func playerRequests(for videoId: String) async -> [String] {
        await api.requests.filter { $0.hasSuffix(" \(videoId)") && !$0.hasPrefix("next ") && !$0.hasPrefix("search ") }
    }

    /// The steps of the current load that its timeline shows.
    var steps: [String] { vm.session.timeline.steps.map(\.text) }
}

// MARK: - Answers and files

@MainActor
enum ScriptedMedia {
    /// The contents of a file in `Media`.
    static func data(_ name: String) throws -> Data { try Data(contentsOf: file(name)) }

    static func file(_ name: String) throws -> URL {
        try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Media"))
    }

    /// A copy of a file in `Media` under a URL of its own, as the track cache is the whole app's.
    static func copy(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try FileManager.default.copyItem(at: file(name), to: url)
        return url
    }

    nonisolated static let playerScript = YouTubePlayerScript(
        version: "scripted", variant: .main, signatureTimestamp: 20437, source: "")

    static func remote(_ path: String) throws -> URL { try #require(URL(string: "https://example.invalid/\(path)")) }

    static func video(_ height: Int, codec: String, url: URL) -> VideoFormat {
        VideoFormat(
            label: "\(height)p", width: height * 16 / 9, height: height, fps: 30, mimeType: codec, url: url)
    }

    static func h264(_ height: Int, url: URL) -> VideoFormat {
        video(height, codec: "video/mp4; codecs=\"avc1.640028\"", url: url)
    }

    static func audio(url: URL) -> VideoFormat {
        VideoFormat(
            label: "audio", width: 0, height: 0, fps: 0, mimeType: "audio/mp4; codecs=\"mp4a.40.2\"", url: url)
    }

    /// Dolby Digital Plus 5.1, as the TV sign-in's answer lists a video's surround sound.
    static func surroundAudio(url: URL) -> VideoFormat {
        VideoFormat(
            label: "audio", width: 0, height: 0, fps: 0, mimeType: "audio/mp4; codecs=\"ec-3\"", url: url,
            bitrate: 384_000, audioChannels: 6)
    }

    static func answer(
        _ videoId: String, formats: [VideoFormat] = [], hls: URL? = nil
    ) -> Result<PlayerInfo, any Error> {
        .success(
            PlayerInfo(
                video: PlaybackFixtures.video(videoId), formats: formats, hlsURL: hls, dashURL: nil,
                captionTracks: [], trackingURLs: nil, endCards: []))
    }
}

// MARK: - Another video replaces the load

extension ScriptedPlayer {
    private static let nextId = "next"

    /// Loads another video, whose answer has no stream, to its end.
    func loadNext() async {
        await api.answer(
            .iOS, for: Self.nextId, with: .success(PlaybackFixtures.streamlessInfo(Self.nextId, from: "next")))
        // Audio-only is the replaced load's.
        vm.isAudioOnlyMode = false
        vm.load(video: PlaybackFixtures.video(Self.nextId))
        await vm.session.loadTask?.value
    }

    /// The replaced load left nothing on the next video.
    func expectOnlyNext(sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(vm.currentVideo?.id == Self.nextId, sourceLocation: sourceLocation)
        #expect(vm.playerInfo?.video.title == "next", sourceLocation: sourceLocation)
        #expect(vm.player.currentItem == nil, sourceLocation: sourceLocation)
        #expect(vm.route == nil, sourceLocation: sourceLocation)
        #expect(vm.availableFormats.isEmpty, sourceLocation: sourceLocation)
        #expect(vm.hlsVariantURLs.isEmpty, sourceLocation: sourceLocation)
        #expect(vm.session.savedPositionToRestore == nil, sourceLocation: sourceLocation)
        #expect(vm.trackServer == nil, sourceLocation: sourceLocation)
        #expect(!vm.isLoading, sourceLocation: sourceLocation)
    }
}
