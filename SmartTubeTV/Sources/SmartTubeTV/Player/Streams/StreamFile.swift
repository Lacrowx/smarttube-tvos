import Foundation
import SmartTubeCore
import os

private let fileLog = Logger(subsystem: appSubsystem, category: "StreamFile")

/// A file on a stream server, read by byte ranges. Fresh addresses are refused for a moment (403 for ~1.5 s):
/// every request is retried within `deadline`.
struct StreamFile: Sendable {
    let url: URL
    let userAgent: String
    let http: any MediaHTTP
    var overIPv4 = false
    /// Until when a request has to be answered, retries included.
    var deadline = PlaybackTuning.fileRequestDeadline
    var retries = true
    /// Whether requests go to the faster server that `StreamHosts` found.
    var reroutes = true

    // MARK: Indexes

    private static let webMHeaderBytes = 64 * 1024
    /// A WebM header (with its cues) larger than this is not fetched.
    private static let maximumWebMHeaderBytes = 8 * 1024 * 1024
    private static let mp4HeaderBytes = 256 * 1024

    /// The index of a WebM file and where its segments are.
    func webMIndex() async -> (index: WebMIndex, segments: FileSegments)? {
        var length = Self.webMHeaderBytes
        for _ in 0..<3 {
            guard let start = await start(length: length) else { return nil }
            switch WebMIndex.parse([UInt8](start.bytes)) {
            case .complete(let index):
                return (
                    index,
                    FileSegments(
                        file: self,
                        ranges: index.segments.map { segment in
                            segment.start...(segment.end ?? max(segment.start, start.fileLength - 1))
                        })
                )
            case .needsBytes(let needed) where needed > length && needed <= Self.maximumWebMHeaderBytes:
                length = needed
            default: return nil
            }
        }
        return nil
    }

    func mp4Index(within length: Int = mp4HeaderBytes) async -> DASHSegmentIndex? {
        await mp4Start(length: length).flatMap(DASHSegmentIndex.parse)
    }

    /// The start of an MP4 file, with its index.
    func mp4Start(length: Int = mp4HeaderBytes) async -> Data? { await start(length: length)?.bytes }

    /// The first bytes of the file, up to `length`, and how long it is.
    private func start(length: Int) async -> (bytes: Data, fileLength: Int64)? {
        guard let response = try? await open(0...Int64(length - 1), exactly: false),
            let fileLength = response.head.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last
                .flatMap({ Int64($0) }),
            let bytes = try? await response.body.reduce(into: Data(), { $0.append($1) })
        else { return nil }
        return (bytes, fileLength)
    }

    // MARK: Ranges

    /// Passes on the bytes of `range` while they arrive. A connection lost on the way is replaced: it goes on where
    /// that one ended.
    /// - Parameter response: the range's, when it was asked for already.
    func deliver(
        _ range: ClosedRange<Int64>, from response: StreamedResponse, to receive: (Data) async throws -> Void
    ) async throws {
        var response = response
        var position = range.lowerBound
        while true {
            let start = position
            do {
                for try await piece in response.body {
                    try await receive(piece)
                    position += Int64(piece.count)
                }
                // A cancelled download just ends.
                try Task.checkCancellation()
                return
            } catch  where position > start && FreshURLRetry.isRetryable(status: nil, error: error) {
                fileLog.notice(
                    "connection lost after \(position - start) bytes: \(error.localizedDescription, privacy: .public)")
            }
            response = try await open(position...range.upperBound)
        }
    }

    /// Asks for `range`; only a 206 answer of that length counts, or of at most that length when not `exactly`, as a
    /// file may end sooner.
    func open(_ range: ClosedRange<Int64>, exactly: Bool = true) async throws -> StreamedResponse {
        func tryOnce(_ remaining: Duration) async -> (value: Result<StreamedResponse, any Error>, retry: Bool) {
            var request = URLRequest(
                url: reroutes ? StreamHosts.shared.reroute(url) : url,
                timeoutInterval: FreshURLRetry.requestTimeout(remaining: remaining, cap: 30))
            request.setHeaders(StreamHeaders(userAgent: userAgent))
            request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
            do {
                let response = try await http.stream(request, overIPv4: overIPv4)
                let status = response.head.statusCode
                guard status == 206 else {
                    return (
                        .failure(HTTPRefusal(status: status)), FreshURLRetry.isRetryable(status: status, error: nil)
                    )
                }
                let length = response.head.expectedContentLength
                guard exactly ? length == range.count : length <= range.count else {
                    fileLog.error("range answer of \(length) bytes, expected \(range.count)")
                    return (.failure(URLError(.badServerResponse)), false)
                }
                return (.success(response), false)
            } catch {
                return (.failure(error), FreshURLRetry.isRetryable(status: nil, error: error))
            }
        }
        return try await FreshURLRetry.run(deadline: deadline) { remaining in
            let (value, retry) = await tryOnce(remaining)
            return (value, retry && retries)
        }.get()
    }

    struct HTTPRefusal: Error {
        let status: Int
    }
}

/// The segments of a file, by their place in it.
struct FileSegments: SegmentSource {
    private static let partSize = 2 * 1024 * 1024
    private static let partsAhead = 5

    let file: StreamFile
    let ranges: [ClosedRange<Int64>]
    var lengths: [Int] { ranges.map(\.count) }

    init(file: StreamFile, ranges: [ClosedRange<Int64>]) {
        self.file = file
        self.ranges = ranges
    }

    init(file: StreamFile, index: DASHSegmentIndex) {
        self.init(file: file, ranges: index.segments.map { $0.offset...($0.offset + $0.length - 1) })
    }

    /// Reads a segment in parts, several at once: the CDN serves one range at ~60 Mbit/s at most. Only the first of
    /// them can be passed on, and on a slow line the others take its share. So it starts with one, and each part
    /// that has arrived lets one more run ahead.
    func deliver(_ number: Int, to receive: (Data) async throws -> Void) async throws {
        let parts = Self.parts(of: ranges[number])
        var openings: [Task<StreamedResponse, any Error>] = []
        defer { openings.forEach { $0.cancel() } }
        for (position, part) in parts.enumerated() {
            let wanted = parts.prefix(position + 1 + min(position, Self.partsAhead))
            openings += wanted.dropFirst(openings.count).map { part in
                Task<StreamedResponse, any Error> { try await file.open(part) }
            }
            let opening = openings[position]
            let response = try await withTaskCancellationHandler {
                try await opening.value
            } onCancel: {
                opening.cancel()
            }
            try await file.deliver(part, from: response, to: receive)
        }
    }

    private static func parts(of range: ClosedRange<Int64>) -> [ClosedRange<Int64>] {
        stride(from: range.lowerBound, through: range.upperBound, by: partSize).map { start in
            start...min(range.upperBound, start + Int64(partSize) - 1)
        }
    }
}
