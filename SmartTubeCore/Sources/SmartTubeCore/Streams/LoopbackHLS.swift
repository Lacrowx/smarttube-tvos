import Foundation

// MARK: - Loopback HLS server parts
//
// The pure parts of the local servers in SmartTubeTV (`WebMRemuxServer`, `IPv4StreamServer`): HTTP
// request reading, byte ranges, path routing, download partitioning, playlists and the
// bookkeeping of who waits for a segment download.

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

    /// Reads a request once its header (up to the blank line) is complete.
    public static func parse(_ bytes: [UInt8]) -> ParseResult {
        let end: [UInt8] = [13, 10, 13, 10]
        guard let headerEnd = bytes.indices.dropLast(3).first(where: { bytes[$0..<$0 + 4].elementsEqual(end) }) else {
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

    /// The status line and headers that pass on `response`, whose body follows as it arrives.
    public static func header(passingOn response: HTTPURLResponse) -> String {
        let passedOn = ["Content-Type", "Content-Length", "Content-Range", "Accept-Ranges"]
        let fields = passedOn.compactMap { name in
            response.value(forHTTPHeaderField: name).map { "\(name): \($0)\r\n" }
        }
        return "HTTP/1.1 \(response.statusCode) \r\n\(fields.joined())Connection: close\r\n\r\n"
    }

    public static let badGateway = "HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
    public static let notFound = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
}

/// The resources the WebM server serves.
public enum WebMRemuxRoute: Equatable, Sendable {
    case multivariant
    case audioPlaylist
    case mediaPlaylist(variant: Int)
    case initSegment(variant: Int)
    case segment(variant: Int, number: Int)

    /// `/multivariant.m3u8`, `/audio.m3u8`, `/v<n>/video.m3u8`, `/v<n>/init.mp4`, `/v<n>/<k>.m4s`.
    public init?(path: String) {
        switch path {
        case "/multivariant.m3u8": self = .multivariant
        case "/audio.m3u8": self = .audioPlaylist
        default:
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 3, parts[0].isEmpty, parts[1].hasPrefix("v"), let variant = Int(parts[1].dropFirst()),
                variant >= 0
            else { return nil }
            switch parts[2] {
            case "video.m3u8": self = .mediaPlaylist(variant: variant)
            case "init.mp4": self = .initSegment(variant: variant)
            default:
                guard parts[2].hasSuffix(".m4s"), let number = Int(parts[2].dropLast(4)), number >= 0 else {
                    return nil
                }
                self = .segment(variant: variant, number: number)
            }
        }
    }
}

public enum WebMRemuxDownload {
    /// Splits `start...end` into up to `maximumParts` contiguous ranges of about `partSize`
    /// bytes, fetched in parallel (the CDN serves one large range slowly). A range of at most
    /// `partSize` bytes stays one request.
    public static func parts(start: Int64, end: Int64, partSize: Int64, maximumParts: Int) -> [ClosedRange<Int64>] {
        guard end >= start else { return [] }
        let length = end - start + 1
        guard length > partSize, maximumParts > 1 else { return [start...end] }
        let count = min(maximumParts, Int((length + partSize - 1) / partSize))
        let size = (length + Int64(count) - 1) / Int64(count)
        return (0..<count).map { part in
            (start + Int64(part) * size)...min(end, start + Int64(part + 1) * size - 1)
        }
    }
}

public enum WebMRemuxPlaylists {
    /// The media playlist of one WebM variant: one fragmented-MP4 segment per cue point.
    public static func media(segments: [WebMIndex.Segment]) -> String {
        let target = DASHToHLS.targetDuration(segments.map(\.durationSeconds))
        var lines = [
            "#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(target)", "#EXT-X-PLAYLIST-TYPE:VOD",
            "#EXT-X-INDEPENDENT-SEGMENTS", "#EXT-X-MAP:URI=\"init.mp4\"",
        ]
        for (number, segment) in segments.enumerated() {
            lines.append("#EXTINF:\(String(format: "%.5f", segment.durationSeconds)),")
            lines.append("\(number).m4s")
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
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

/// Which player requests wait for each segment download. A download nobody waits for any
/// more (its connection closed, or a prefetch the player moved away from) can be cancelled.
public struct SegmentWaiters<Key: Hashable>: Sendable where Key: Sendable {
    /// One waiting request: leaving with it twice (cancelled, then done) counts once, so it
    /// can't take another request's place.
    public struct Ticket: Hashable, Sendable {
        public let key: Key
        let id: Int
    }

    private var waiting: [Key: Set<Int>] = [:]
    private var nextID = 0

    public init() {}

    public mutating func join(_ key: Key) -> Ticket {
        nextID += 1
        waiting[key, default: []].insert(nextID)
        return Ticket(key: key, id: nextID)
    }

    /// Returns `true` when the last waiter of a still-running download left.
    public mutating func leave(_ ticket: Ticket) -> Bool {
        guard waiting[ticket.key]?.remove(ticket.id) != nil else { return false }
        guard waiting[ticket.key]?.isEmpty == true else { return false }
        waiting[ticket.key] = nil
        return true
    }

    /// The downloads in `keys` nobody waits for, except those in `keeping`.
    public func unwaited(among keys: [Key], keeping: Set<Key>) -> [Key] {
        keys.filter { waiting[$0] == nil && !keeping.contains($0) }
    }
}
