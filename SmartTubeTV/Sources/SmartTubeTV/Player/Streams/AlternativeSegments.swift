import Foundation
import SmartTubeCore
import os

private let segmentLog = Logger(subsystem: appSubsystem, category: "AlternativeSegments")

/// The segments of one file that can be had from several places. Where one fails, also midway through a segment,
/// the next goes on from there: the bytes are the same, so AVPlayer doesn't notice.
struct AlternativeSegments: SegmentSource {
    private let places: [any SegmentSource]
    /// The place that worked last, which is asked first.
    private let current = OSAllocatedUnfairLock(initialState: 0)

    var lengths: [Int] { places[0].lengths }

    /// - Parameter places: at least one; each gives up within `PlaybackTuning.alternativeDeadline`.
    init(_ places: [any SegmentSource]) { self.places = places }

    func deliver(_ number: Int, to receive: (Data) async throws -> Void) async throws {
        var passedOn = PassedOnBytes()
        let first = current.withLock { $0 }
        for turn in places.indices {
            let place = (first + turn) % places.count
            passedOn.startOver()
            do {
                try await places[place].deliver(number) { try await passedOn.pass(on: $0, to: receive) }
                return
            } catch {
                guard !Task.isCancelled else { throw error }
                let next = (place + 1) % places.count
                current.withLock { $0 = next }
                segmentLog.notice(
                    "segment \(number): place \(place) failed after \(passedOn.arrived) bytes, \(String(describing: error), privacy: .public)"
                )
                guard turn < places.count - 1 else { throw error }
            }
        }
    }
}
