import Foundation
import SmartTubeCore

/// What one load did, step by step: shown by Stats for Nerds and written to the playback dump.
struct LoadTimeline {
    struct Step: Equatable {
        let time: Date
        let text: String
    }

    static let stepLimit = 100

    private let start: Date
    private(set) var steps: [Step] = []

    init(start: Date = Date()) {
        self.start = start
    }

    mutating func add(_ text: String, at time: Date = Date()) {
        steps = (steps + [Step(time: time, text: text)]).suffix(Self.stepLimit)
    }

    /// The steps and the load's own requests among the journal's `entries`, by time, as
    /// `+1.2s …`. The video and the start time tell this load's requests from those of an earlier
    /// run of the app, whose loads had the same numbers.
    func lines(entries: [ResponseJournal.Entry], videoId: String) -> [String] {
        let requests = entries.filter { $0.load != nil && $0.videoId == videoId && $0.time >= start }
        return (steps + requests.map { Step(time: $0.time, text: Self.text(of: $0)) })
            .sorted { $0.time < $1.time }
            .map { String(format: "+%.1fs ", $0.time.timeIntervalSince(start)) + $0.text }
    }

    private static func text(of entry: ResponseJournal.Entry) -> String {
        let outcome = entry.problem ?? "\(entry.status ?? 0)"
        return "asked \(entry.client) /\(entry.endpoint): \(outcome), \(entry.milliseconds) ms"
    }
}
