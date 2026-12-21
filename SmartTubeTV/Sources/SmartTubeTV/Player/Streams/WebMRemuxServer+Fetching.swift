import Foundation
import SmartTubeCore

extension WebMRemuxServer {
    private static let headerBytes = 64 * 1024
    /// A WebM header (with its cues) larger than this is not fetched.
    static let maximumHeaderBytes = 8 * 1024 * 1024
    private static let partSize: Int64 = 4 * 1024 * 1024
    private static let parallelParts = 6

    static func fetchIndex(_ url: URL, client: Client) async -> WebMIndex? {
        var length = headerBytes
        for _ in 0..<3 {
            guard let data = await fetch(url, from: 0, through: Int64(length - 1), exact: false, client: client)
            else { return nil }
            switch WebMIndex.parse(data) {
            case .complete(let index): return index
            case .needsBytes(let needed) where needed > length && needed <= maximumHeaderBytes: length = needed
            default: return nil
            }
        }
        return nil
    }

    static func fetchAudioIndex(_ url: URL, client: Client) async -> DASHSegmentIndex? {
        guard let data = await fetch(url, from: 0, through: 262_143, exact: false, client: client) else {
            return nil
        }
        return DASHSegmentIndex.parse(Data(data))
    }

    /// GET of the bytes `start...end` (to the end of the file when `end` is nil). Only a 206
    /// answer counts, of exactly that length when `exact` (at most that length otherwise, as a
    /// file may end sooner). Retries while the CDN still refuses fresh URLs (403 for ~1.5 s) or
    /// the network hiccups, within `PlaybackTuning.remuxFetchDeadline`.
    private static func fetch(
        _ url: URL, from start: Int64, through end: Int64?, exact: Bool, client: Client
    ) async -> [UInt8]? {
        let expected = end.map { Int($0 - start + 1) }
        func tryOnce(_ remaining: Duration) async -> (value: [UInt8]?, retry: Bool) {
            var request = URLRequest(
                url: StreamHosts.shared.reroute(url),
                timeoutInterval: FreshURLRetry.requestTimeout(remaining: remaining, cap: 30))
            request.setHeaders(StreamHeaders(userAgent: client.userAgent))
            request.setValue("bytes=\(start)-" + (end.map(String.init) ?? ""), forHTTPHeaderField: "Range")
            do {
                let (data, response) = try await client.http.data(for: request, over: client.connections)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 206 else { return (nil, FreshURLRetry.isRetryable(status: status, error: nil)) }
                if let expected, exact ? data.count != expected : data.count > expected {
                    remuxLog.error("range answer of \(data.count) bytes, expected \(expected)")
                    return (nil, false)
                }
                return ([UInt8](data), false)
            } catch {
                return (nil, FreshURLRetry.isRetryable(status: nil, error: error))
            }
        }
        return await FreshURLRetry.run(deadline: PlaybackTuning.remuxFetchDeadline, attempt: tryOnce)
    }

    /// Fetches `start...end` as up to `parallelParts` concurrent ranges of about `partSize`
    /// (`WebMRemuxDownload.parts`): the CDN serves one large range at ~60 Mbit/s, so a 25 MB 4K
    /// segment took ~4 s on its own. An open-ended range (the last segment) is one request. The
    /// parts are written straight into one buffer.
    static func fetchParallel(_ url: URL, start: Int64, end: Int64?, client: Client) async -> [UInt8]? {
        guard let end else { return await fetch(url, from: start, through: nil, exact: false, client: client) }
        guard end >= start else { return nil }
        let parts = WebMRemuxDownload.parts(start: start, end: end, partSize: partSize, maximumParts: parallelParts)
        guard parts.count > 1 else {
            return await fetch(url, from: start, through: end, exact: true, client: client)
        }
        let results = await withTaskGroup(of: (Int, [UInt8]?).self) { group in
            for (position, part) in parts.enumerated() {
                group.addTask {
                    (
                        position,
                        await fetch(
                            url, from: part.lowerBound, through: part.upperBound, exact: true, client: client)
                    )
                }
            }
            var results = [[UInt8]?](repeating: nil, count: parts.count)
            for await (position, data) in group {
                // One missing part fails the segment: the others' downloads are wasted.
                if data == nil { group.cancelAll() }
                results[position] = data
            }
            return results
        }
        guard results.allSatisfy({ $0 != nil }) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(Int(end - start + 1))
        for part in results { bytes += part ?? [] }
        return bytes
    }
}
