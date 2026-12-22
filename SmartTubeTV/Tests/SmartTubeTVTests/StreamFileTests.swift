import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// How the segments of a file on a stream server are downloaded.

@Suite("Stream file", .timeLimit(.minutes(1)))
struct StreamFileTests {
    private let http = ScriptedMediaHTTP()
    private let url = URL(string: "https://example.invalid/video")!

    private func segments(_ ranges: ClosedRange<Int64>..., overIPv4: Bool = false) -> FileSegments {
        FileSegments(file: StreamFile(url: url, userAgent: "test", http: http, overIPv4: overIPv4), ranges: ranges)
    }

    private func bytes(_ number: Int, of segments: FileSegments) async throws -> Data {
        var bytes = Data()
        try await segments.deliver(number) { bytes += $0 }
        return bytes
    }

    @Test("A segment is its range of the file")
    func ranges() async throws {
        http.answer(url, status: 206, with: Data(0..<100))
        #expect(try await bytes(1, of: segments(10...59, 60...99)) == Data(60..<100))
        #expect(http.requests.map(\.range) == ["bytes=60-99"])
        #expect(http.requestsOverIPv4.isEmpty)
    }

    @Test("The segments of a WebM file are its clusters, the last one up to the end of the file")
    func webMIndex() async throws {
        let file = try await ScriptedMedia.data("video.webm")
        http.answer(url, status: 206, with: file)
        let (index, segments) = try #require(await segments(0...0).file.webMIndex())
        #expect(segments.ranges.count == index.segments.count)
        #expect(segments.ranges.first?.lowerBound == index.segments.first?.start)
        #expect(segments.ranges.last?.upperBound == Int64(file.count - 1))
    }

    @Test("A file issued to an IPv4 address is loaded over IPv4")
    func overIPv4() async throws {
        http.answer(url, status: 206, with: Data(0..<100))
        #expect(try await bytes(0, of: segments(10...59, overIPv4: true)) == Data(10..<60))
        #expect(http.requestsOverIPv4.count == 1)
    }

    @Test("A large segment is read in parts and put together in order")
    func parts() async throws {
        let file = Data((0..<6_000_000).map { UInt8(truncatingIfNeeded: $0 / 1000) })
        http.answer(url, status: 206, with: file)
        #expect(try await bytes(0, of: segments(0...4_999_999)) == file.prefix(5_000_000))
        #expect(
            Set(http.requests.map(\.range)) == ["bytes=0-2097151", "bytes=2097152-4194303", "bytes=4194304-4999999"])
    }

    @Test("Only the first part is asked for until it has arrived")
    func firstPartAlone() async throws {
        http.answer(url, status: 206, with: Data(count: 9_000_000))
        var requestsMeanwhile: [Int] = []
        try await segments(0...7_999_999).deliver(0) { _ in requestsMeanwhile.append(http.requests.count) }
        #expect(requestsMeanwhile.prefix(2) == [1, 1])
        #expect(http.requests.count == 4)
    }

    @Test("A download that breaks off goes on where it ended")
    func brokenConnection() async throws {
        http.answer(url, status: 206, with: Data(0..<100))
        http.breakOffNext()
        #expect(try await bytes(0, of: segments(10...59)) == Data(10..<60))
        #expect(http.requests.map(\.range) == ["bytes=10-59", "bytes=35-59"])
    }

    @Test("An answer of another length than asked for is refused")
    func wrongLength() async throws {
        http.answer(url, status: 206, with: Data(0..<30))
        await #expect(throws: URLError.self) { try await bytes(0, of: segments(10...59)) }
    }

    @Test("What is refused for good fails at once")
    func refused() async throws {
        http.answer(url, status: 410, with: Data())
        await #expect(throws: StreamFile.HTTPRefusal.self) { try await bytes(0, of: segments(10...59)) }
        #expect(http.requests.count == 1)
    }

    @Test("Segments come from the faster server")
    func fasterServer() async throws {
        let id = UUID().uuidString.prefix(8).lowercased()
        let path = "googlevideo.com/videoplayback/mn/sn-\(id)a,sn-\(id)b/mvi/4/fvip/3/video.webm"
        let slow = try #require(URL(string: "https://rr4---sn-\(id)a.\(path)"))
        let mirror = try #require(URL(string: "https://rr3---sn-\(id)b.\(path)"))
        http.answer(mirror, status: 206, with: Data(0..<100))
        StreamHosts.shared.markSlow(try #require(slow.host()))
        _ = try await StreamFile(url: slow, userAgent: "test", http: http).open(0...9)
        #expect(http.requests.map(\.url) == [mirror])
    }
}
