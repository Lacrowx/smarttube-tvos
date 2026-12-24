import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

/// Has one segment. The first `failures` times it is asked for, it stops after `sent` bytes with an error.
private final class ScriptedSegments: SegmentSource, @unchecked Sendable {
    static let segment = Data(0..<100)

    let lengths = [segment.count]
    private let lock = NSLock()
    private var failures: Int
    private let sent: Int
    private var asked = 0
    var requests: Int { lock.withLock { asked } }

    init(failures: Int = 0, sent: Int = 0) {
        self.failures = failures
        self.sent = sent
    }

    func deliver(_ number: Int, to receive: (Data) async throws -> Void) async throws {
        let fails = lock.withLock {
            asked += 1
            failures -= 1
            return failures >= 0
        }
        let bytes = fails ? Self.segment.prefix(sent) : Self.segment
        for start in stride(from: 0, to: bytes.count, by: 15) {
            try await receive(bytes[start..<min(start + 15, bytes.count)])
        }
        if fails { throw URLError(.timedOut) }
    }
}

@Suite("Segments from several places", .timeLimit(.minutes(1)))
struct AlternativeSegmentsTests {
    private func segment(of source: AlternativeSegments) async throws -> Data {
        var received = Data()
        try await source.deliver(0) { received += $0 }
        return received
    }

    @Test("A segment that breaks off goes on from the other place, without a gap or a repeat", arguments: [0, 37, 99])
    func goesOn(sent: Int) async throws {
        let (first, second) = (ScriptedSegments(failures: 1, sent: sent), ScriptedSegments())
        #expect(try await segment(of: AlternativeSegments([first, second])) == ScriptedSegments.segment)
        #expect((first.requests, second.requests) == (1, 1))
    }

    @Test("The place that worked is asked first from then on, and the other one again when it fails")
    func staysWithWhatWorks() async throws {
        let (first, second) = (ScriptedSegments(failures: 1), ScriptedSegments())
        let source = AlternativeSegments([first, second])
        for _ in 0..<3 { _ = try await segment(of: source) }
        #expect((first.requests, second.requests) == (1, 3))

        let (failing, back) = (ScriptedSegments(failures: 1), ScriptedSegments(failures: 1, sent: 20))
        let circle = AlternativeSegments([failing, back])
        await #expect(throws: URLError(.timedOut)) { try await segment(of: circle) }
        #expect(try await segment(of: circle) == ScriptedSegments.segment)
        #expect((failing.requests, back.requests) == (2, 1))
    }

    @Test("AVPlayer giving up a segment doesn't make the other place's turn")
    func cancelled() async {
        let (first, second) = (ScriptedSegments(failures: 1), ScriptedSegments())
        let source = AlternativeSegments([first, second])
        let request = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await source.deliver(0) { _ in }
        }
        await #expect(throws: (any Error).self) { try await request.value }
        #expect(second.requests == 0)
    }
}
