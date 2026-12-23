import Foundation

// MARK: - Loopback HLS server parts
//
// The pure parts of the local servers in SmartTubeTV (`TrackServer`, `IPv4StreamServer`): HTTP
// request reading, answers, byte ranges, path routing and playlists.

/// One HTTP/1.1 request as AVPlayer sends it to the loopback server.
public struct LoopbackHTTPRequest: Equatable, Sendable {
    public let method: String
    public let path: String
    public let range: String?

    public enum ParseResult: Equatable, Sendable {
        /// The header has not ended yet: read more.
        case incomplete
        case request(LoopbackHTTPRequest)
        case invalid
    }

    /// A request header longer than this is refused.
    public static let maximumHeaderBytes = 16 * 1024

    /// Where the blank line that ends a header starts; nil while it hasn't arrived.
    static func headerEnd(in bytes: [UInt8]) -> Int? {
        let end: [UInt8] = [13, 10, 13, 10]
        return bytes.indices.dropLast(3).first { bytes[$0..<$0 + 4].elementsEqual(end) }
    }

    /// Reads a request once its header (up to the blank line) is complete.
    public static func parse(_ bytes: [UInt8]) -> ParseResult {
        guard let headerEnd = headerEnd(in: bytes) else {
            return bytes.count > maximumHeaderBytes ? .invalid : .incomplete
        }
        guard headerEnd <= maximumHeaderBytes, let text = String(bytes: bytes[..<headerEnd], encoding: .utf8)
        else { return .invalid }
        let lines = text.components(separatedBy: "\r\n")
        let requestLine = lines[0].split(separator: " ")
        guard requestLine.count >= 2, requestLine[1].hasPrefix("/") else { return .invalid }
        let range = lines.dropFirst().first { $0.lowercased().hasPrefix("range:") }
            .map { $0.dropFirst("range:".count).trimmingCharacters(in: .whitespaces) }
        return .request(LoopbackHTTPRequest(method: String(requestLine[0]), path: String(requestLine[1]), range: range))
    }
}

/// What a `Range` header asks of a body of a known length (RFC 9110, single ranges only).
public enum ByteRange: Equatable, Sendable {
    /// No usable range: send the whole body with 200.
    case full
    case partial(ClosedRange<Int>)
    /// 416: the range starts past the end, or asks for no bytes.
    case unsatisfiable

    public static func resolve(_ header: String?, length: Int) -> ByteRange {
        guard let header, header.hasPrefix("bytes="), !header.contains(",") else { return .full }
        let bounds = header.dropFirst("bytes=".count).split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2 else { return .full }
        if bounds[0].isEmpty {
            guard let suffix = Int(bounds[1]) else { return .full }
            guard suffix > 0, length > 0 else { return .unsatisfiable }
            return .partial(max(0, length - suffix)...(length - 1))
        }
        guard let start = Int(bounds[0]) else { return .full }
        let end = bounds[1].isEmpty ? length - 1 : Int(bounds[1]).map { min($0, length - 1) }
        guard let end else { return .full }
        guard start < length else { return .unsatisfiable }
        return start <= end ? .partial(start...end) : .full
    }
}

public enum LoopbackHTTPResponse {
    /// The status line and headers for a body of `length` bytes served as `range`.
    public static func header(for range: ByteRange, length: Int, contentType: String) -> String {
        let status: String
        let contentLength: Int
        var contentRange = ""
        switch range {
        case .full:
            status = "200 OK"
            contentLength = length
        case .partial(let bytes):
            status = "206 Partial Content"
            contentLength = bytes.count
            contentRange = "Content-Range: bytes \(bytes.lowerBound)-\(bytes.upperBound)/\(length)\r\n"
        case .unsatisfiable:
            status = "416 Range Not Satisfiable"
            contentLength = 0
            contentRange = "Content-Range: bytes */\(length)\r\n"
        }
        return "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(contentLength)\r\n"
            + "\(contentRange)Accept-Ranges: bytes\r\nConnection: close\r\n\r\n"
    }

    /// The status line and headers for a body whose length isn't known, sent as `chunk`s.
    public static func chunkedHeader(contentType: String) -> String {
        "HTTP/1.1 200 OK\r\nContent-Type: \(contentType)\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
    }

    /// `bytes` as the next part of such a body. An empty one ends it.
    public static func chunk(_ bytes: Data) -> Data {
        Data("\(String(bytes.count, radix: 16))\r\n".utf8) + bytes + Data("\r\n".utf8)
    }

    /// The status line and headers that pass on `response`, whose body follows as it arrives.
    public static func header(passingOn response: HTTPURLResponse) -> String {
        let passedOn = ["Content-Type", "Content-Length", "Content-Range", "Accept-Ranges"]
        let fields = passedOn.compactMap { name in
            response.value(forHTTPHeaderField: name).map { "\(name): \($0)\r\n" }
        }
        return "HTTP/1.1 \(response.statusCode) \r\n\(fields.joined())Connection: close\r\n\r\n"
    }

    public static let badGateway = "HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
    /// AVPlayer stops once it has played what it has. After a 502 or 404 it goes on asking and waits.
    public static let gone = "HTTP/1.1 410 Gone\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
    public static let notFound = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
}

/// What `TrackServer` serves.
public enum TrackServerPath: Equatable, Sendable {
    case multivariant
    case playlist(track: Int)
    case initSegment(track: Int)
    case segment(track: Int, number: Int)

    /// `/multivariant.m3u8`, `/<track>/media.m3u8`, `/<track>/init.mp4`, `/<track>/<number>.m4s`.
    public init?(_ path: String) {
        if path == "/multivariant.m3u8" {
            self = .multivariant
            return
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].isEmpty, let track = Int(parts[1]), track >= 0 else { return nil }
        switch parts[2] {
        case "media.m3u8": self = .playlist(track: track)
        case "init.mp4": self = .initSegment(track: track)
        default:
            guard parts[2].hasSuffix(".m4s"), let number = Int(parts[2].dropLast(4)), number >= 0 else { return nil }
            self = .segment(track: track, number: number)
        }
    }
}

public enum TrackServerPlaylists {
    /// The media playlist of a track with segments of these `durations`, in seconds.
    public static func media(durations: [Double]) -> String {
        let target = DASHToHLS.targetDuration(durations)
        var lines = [
            "#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(target)", "#EXT-X-PLAYLIST-TYPE:VOD",
            "#EXT-X-INDEPENDENT-SEGMENTS", "#EXT-X-MAP:URI=\"init.mp4\"",
        ]
        for (number, duration) in durations.enumerated() {
            lines.append("#EXTINF:\(String(format: "%.5f", duration)),")
            lines.append("\(number).m4s")
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }

    /// `playlist` marked as keyframes only, for scrub previews: each segment starts with one.
    /// - Parameter base: where the segments are, as AVPlayer gets them in turn (`ScrubPreviews`).
    public static func keyframesOnly(_ playlist: String, segmentsAt base: String) -> String {
        playlist.components(separatedBy: "\n").flatMap { line in
            if line.hasPrefix("#EXT-X-PLAYLIST-TYPE") { return [line, "#EXT-X-I-FRAMES-ONLY"] }
            return [line.hasSuffix(".m4s") ? base + line : line]
        }
        .joined(separator: "\n")
    }

    /// `playlist` with an `EXT-X-START` at `seconds` (none for nil or 0), placed with the other
    /// playlist-wide tags, after `#EXTM3U` and the version.
    public static func starting(_ playlist: String, atSeconds seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return playlist }
        var lines = playlist.components(separatedBy: "\n")
        lines.insert(String(format: "#EXT-X-START:TIME-OFFSET=%.3f,PRECISE=YES", seconds), at: min(2, lines.count))
        return lines.joined(separator: "\n")
    }
}
