import Foundation

@testable import SmartTubeCore
@testable import SmartTubeTV

/// Answers SABR requests in the order given, then every one with the header of the file it is for. Requests for
/// files with an address go to `files`.
final class SABRServer: MediaHTTP, @unchecked Sendable {
    enum Answer {
        /// The first `sent` bytes of a piece with `media`, all of them by default. An answer with
        /// `losesConnection` ends in an error.
        case media(Data, sent: Int? = nil, losesConnection: Bool = false)
        /// The header of the file, then an error with `losesConnection`.
        case header(Data, losesConnection: Bool)
        case parts([(type: Int, payload: Data)])
        case refused(status: Int)
    }

    static let address = URL(string: "https://example.invalid/sabr")!
    /// The parts that say an attestation will be needed, or that the media waits for one.
    static func protection(_ status: Int) -> (type: Int, payload: Data) { (58, number(status, field: 1)) }
    static func pause(milliseconds: Int) -> (type: Int, payload: Data) { (35, number(milliseconds, field: 4)) }
    static func move(to address: String) -> (type: Int, payload: Data) { (43, text(address)) }
    static func error(_ name: String) -> (type: Int, payload: Data) { (44, text(name)) }
    /// The part that asks for the video's player answer anew.
    static let reload: (type: Int, payload: Data) = (46, Data())

    let files = ScriptedMediaHTTP()
    private let lock = NSLock()
    private var script: [Answer]
    private var headers: [Int: Data] = [:]
    private var stopping: Set<URL> = []
    private var hanging: Set<Int> = []
    private var hangingSegments: Set<Int> = []
    private var silent: Set<Int> = []
    private var failing: [String: URLError] = [:]
    private var received: [(request: URLRequest, overIPv4: Bool)] = []

    init(_ script: [Answer] = []) { self.script = script }

    var requests: [(request: URLRequest, overIPv4: Bool)] { lock.withLock { received } }

    func serve(header: Data, of format: SABRStream.Format) { lock.withLock { headers[format.id.itag] = header } }

    /// Requests for `format` are never answered.
    func hang(_ format: SABRStream.Format) { lock.withLock { _ = hanging.insert(format.id.itag) } }

    /// Requests for the segments of `format` are never answered, those for its header are.
    func hangSegments(of format: SABRStream.Format) { lock.withLock { _ = hangingSegments.insert(format.id.itag) } }

    /// Requests for `format` time out, as URLSession's do when nothing comes.
    func timeOut(_ format: SABRStream.Format) { lock.withLock { _ = silent.insert(format.id.itag) } }

    /// Requests to `host` end in `error`.
    func fail(_ host: String, with error: URLError.Code) { lock.withLock { failing[host] = URLError(error) } }

    /// The streams at `address` ask for an attestation.
    func stopAfterAMinute(_ address: URL) { lock.withLock { _ = stopping.insert(address) } }

    func data(for request: URLRequest, over connections: MediaConnections) throws -> (Data, URLResponse) {
        throw URLError(.unsupportedURL)
    }

    /// How often a new connection was asked for.
    var renewals: Int { lock.withLock { renewed } }
    private var renewed = 0
    func renewSABRConnection(overIPv4: Bool) { lock.withLock { renewed += 1 } }

    func stream(_ request: URLRequest, overIPv4: Bool) async throws -> StreamedResponse {
        guard request.httpBody != nil else { return try await files.stream(request, overIPv4: overIPv4) }
        guard let url = request.url, let asked = request.httpBody.flatMap(ProtobufMessage.init),
            let id = asked.message(17) ?? asked.message(16), let itag = id.number(1)
        else { throw URLError(.badURL) }
        let (answer, failure) = lock.withLock {
            received.append((request, overIPv4))
            let failure = url.host().flatMap { failing[$0] }
            return (failure != nil || script.isEmpty ? nil : script.removeFirst(), failure)
        }
        if let failure { throw failure }
        // Only a request for a segment names the files the player has the header of.
        let isForSegment = asked.message(2) != nil
        if lock.withLock({ hanging.contains(itag) || isForSegment && hangingSegments.contains(itag) }) {
            let (never, continuation) = AsyncStream.makeStream(of: Void.self)
            for await _ in never {}
            continuation.finish()
            throw CancellationError()
        }
        if lock.withLock({ silent.contains(itag) }) { throw URLError(.timedOut) }
        let isScripted = answer != nil
        let (header, asksForAttestation) = lock.withLock { (headers[itag], stopping.contains(url)) }
        var parts: [(type: Int, payload: Data)] = []
        var (status, error): (Int, URLError?) = (200, nil)
        switch answer ?? header.map({ .media($0) }) ?? .refused(status: 404) {
        case .refused(let code): status = code
        case .parts(let scripted): parts = scripted
        case .media(let media, let sent, let losesConnection):
            let segment = isScripted ? 1 : nil
            parts = Self.media(media, sent: sent ?? media.count, segment: segment, of: id)
            error = losesConnection ? URLError(.networkConnectionLost) : nil
        case .header(let header, let losesConnection):
            parts = Self.media(header, sent: header.count, segment: nil, of: id)
            error = losesConnection ? URLError(.networkConnectionLost) : nil
        }
        if asksForAttestation { parts.append(Self.protection(2)) }
        guard let head = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            throw URLError(.badServerResponse)
        }
        let pieces = parts.map { Self.number($0.type) + Self.number($0.payload.count) + $0.payload }
        return StreamedResponse(
            head: head,
            body: AsyncThrowingStream { continuation in
                for piece in pieces { continuation.yield(piece) }
                continuation.finish(throwing: error)
            })
    }

    /// - Parameter segment: nil for the file's header.
    private static func media(
        _ media: Data, sent: Int, segment: Int?, of format: ProtobufMessage
    ) -> [(type: Int, payload: Data)] {
        var id = Data()
        id.appendVarintField(fieldNumber: 1, value: format.number(1) ?? 0)
        id.appendVarintField(fieldNumber: 2, value: format.number(2) ?? 0)
        var header = Data()
        header.appendVarintField(fieldNumber: 1, value: 0)
        if let segment {
            header.appendVarintField(fieldNumber: 9, value: segment)
        } else {
            header.appendVarintField(fieldNumber: 8, value: 1)
        }
        header.appendLenField(fieldNumber: 13, value: id)
        header.appendVarintField(fieldNumber: 14, value: media.count)
        let bodies = stride(from: 0, to: sent, by: 10).map { Data([0]) + media[$0..<min(sent, $0 + 10)] }
        return [(20, header)] + bodies.map { (21, $0) } + (sent == media.count ? [(22, Data([0]))] : [])
    }

    private static func text(_ value: String) -> Data {
        var data = Data()
        data.appendLenField(fieldNumber: 1, value: Data(value.utf8))
        return data
    }

    private static func number(_ value: Int, field: Int) -> Data {
        var data = Data()
        data.appendVarintField(fieldNumber: field, value: value)
        return data
    }

    /// In UMP's encoding, always in its longest form.
    static func number(_ value: Int) -> Data {
        Data([0xF0]) + (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }
}

extension SABRStream {
    static func format(
        _ itag: Int, height: Int = 0, fps: Int = 30, _ mimeType: String, length: Int64? = nil
    ) -> Format {
        Format(
            id: FormatID(itag: itag, lastModified: 1, tags: nil),
            description: VideoFormat(
                label: "\(height)p", width: height * 16 / 9, height: height, fps: fps, mimeType: mimeType),
            length: length)
    }

    static func scripted(_ formats: [Format], at address: URL = SABRServer.address) -> SABRStream {
        SABRStream(url: address, formats: formats, client: .iOSGoogleApp, configuration: Data("c".utf8))
    }
}
