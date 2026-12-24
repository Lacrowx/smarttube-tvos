import Foundation
import os

@testable import SmartTubeCore
@testable import SmartTubeTV

/// A live stream in segments of a second, which gets one longer whenever it is asked how far it has got, until it ends.
final class LiveSABRServer: MediaHTTP {
    static let video = format(137, "video/mp4; codecs=\"avc1.4D400A\"", height: 1080)
    static let audio = format(140, "audio/mp4; codecs=\"mp4a.40.2\"")
    static var stream: SABRStream {
        var stream = SABRStream.scripted([video, audio])
        stream.liveSegmentMs = 1000
        return stream
    }

    private static func format(_ itag: Int, _ mimeType: String, height: Int = 0) -> SABRStream.Format {
        SABRStream.Format(
            id: SABRStream.FormatID(itag: itag, lastModified: nil, tags: nil),
            description: VideoFormat(
                label: "\(height)p", width: height * 16 / 9, height: height, fps: 10, mimeType: mimeType,
                bitrate: 100_000))
    }

    /// Called before each half of an answer is sent, with its index.
    private let beforeHalf: @Sendable (Int) -> Void
    private let segments: [Int: [Data]]
    private let state: OSAllocatedUnfairLock<State>
    private struct State {
        var newest: Int
        var isSilent = false
        var breaksOff = false
    }

    /// - Parameter newest: the segment it has got to before it is first asked.
    @MainActor init(newest: Int, beforeHalf: @escaping @Sendable (Int) -> Void = { _ in }) throws {
        self.beforeHalf = beforeHalf
        segments = [
            137: try Self.segments(of: ScriptedMedia.data("live-video.mp4")),
            140: try Self.segments(of: ScriptedMedia.data("live-audio.mp4")),
        ]
        state = OSAllocatedUnfairLock(initialState: State(newest: newest))
    }

    /// Says nothing any more about how far the stream has got.
    func fallSilent() { state.withLock { $0.isSilent = true } }
    /// Segments stop half way.
    func breakOff() { state.withLock { $0.breaksOff = true } }

    /// Each begins with what describes the track, as YouTube's do.
    private static func segments(of file: Data) -> [Data] {
        var (description, segments, offset) = (Data(), [Data](), 0)
        while offset < file.count {
            let size = file[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
            let box = file[offset..<offset + size]
            switch String(bytes: box[offset + 4..<offset + 8], encoding: .ascii) {
            case "ftyp", "moov": description += box
            case "moof": segments.append(description + box)
            case "mdat": segments[segments.count - 1] += box
            default: break
            }
            offset += size
        }
        return segments
    }

    func data(for request: URLRequest, over connections: MediaConnections) throws -> (Data, URLResponse) {
        throw URLError(.unsupportedURL)
    }
    func renewSABRConnection(overIPv4: Bool) {}

    func stream(_ request: URLRequest, overIPv4: Bool) throws -> StreamedResponse {
        guard let url = request.url, let asked = request.httpBody.flatMap(ProtobufMessage.init),
            let itag = (asked.message(17) ?? asked.message(16))?.number(1), let segments = segments[itag],
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { throw URLError(.badURL) }
        var parts: [(type: Int, payload: Data)]
        if asked.message(2) == nil {
            parts = try [head(upTo: segments.count - 1)]
        } else {
            let segment = segments[min(segments.count - 1, (asked.message(1)?.number(28) ?? 0) / 1000)]
            let breaksOff = state.withLock { $0.breaksOff }
            parts = Self.media(
                breaksOff ? segment.dropLast(segment.count / 4) : segment, itag: itag, isWhole: !breaksOff)
        }
        let answer = parts.reduce(Data()) {
            $0 + SABRServer.number($1.type) + SABRServer.number($1.payload.count) + $1.payload
        }
        return StreamedResponse(
            head: response,
            body: Self.body(
                of: [answer.prefix(answer.count / 2), answer.dropFirst(answer.count / 2)], before: beforeHalf))
    }

    /// Sends a part once the one before was read.
    private static func body(
        of parts: [Data], before send: @escaping @Sendable (Int) -> Void
    ) -> AsyncThrowingStream<Data, any Error> {
        let next = OSAllocatedUnfairLock(initialState: 0)
        return AsyncThrowingStream {
            let index = next.withLock { next in
                defer { next += 1 }
                return next
            }
            guard parts.indices.contains(index) else { return nil }
            send(index)
            return parts[index]
        }
    }

    private func head(upTo last: Int) throws -> (type: Int, payload: Data) {
        let (newest, hasEnded) = try state.withLock { state in
            if state.isSilent { throw URLError(.timedOut) }
            defer { state.newest = min(last, state.newest + 1) }
            return (state.newest, state.newest == last)
        }
        var head = Data()
        for (field, value) in [
            (4, newest * 1000), (12, 0), (13, 1000), (14, (newest - (hasEnded ? 0 : 1)) * 1000), (15, 1000),
        ] {
            head.appendVarintField(fieldNumber: field, value: value)
        }
        return (31, head)
    }

    /// In two parts and without its length, as live segments come.
    private static func media(_ media: Data, itag: Int, isWhole: Bool) -> [(type: Int, payload: Data)] {
        var id = Data()
        id.appendVarintField(fieldNumber: 1, value: itag)
        var header = Data()
        header.appendVarintField(fieldNumber: 1, value: 0)
        header.appendVarintField(fieldNumber: 9, value: 1)
        header.appendLenField(fieldNumber: 13, value: id)
        let start = media.count / 3
        return [(20, header), (21, Data([0]) + media.prefix(start)), (21, Data([0]) + media.dropFirst(start))]
            + (isWhole ? [(22, Data([0]))] : [])
    }
}
