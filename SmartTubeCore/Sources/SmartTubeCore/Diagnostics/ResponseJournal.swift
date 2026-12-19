import Foundation
import os

// MARK: - ResponseJournal
//
// What YouTube answered, kept on this device, so a bug can be traced after it was noticed. Every
// InnerTube JSON request leaves an entry (the last `entryLimit`). The answer's body is written
// only when something was wrong with it, or while `recordsEverything` is on. `ResponseRedactor`
// takes private values out before a body reaches the disk (`ResponseJournalFolder`).

public final class ResponseJournal: Sendable {
    /// The app's journal, in the Caches folder.
    public static let shared = ResponseJournal(
        folder: URL.cachesDirectory.appending(path: "ResponseJournal", directoryHint: .isDirectory))

    public struct Entry: Codable, Sendable, Equatable {
        public let id: Int
        public let time: Date
        public let endpoint: String
        /// The client's log label, e.g. `TV`.
        public let client: String
        /// nil when no answer came.
        public let status: Int?
        public let bytes: Int
        public let milliseconds: Int
        /// The load that asked (`LoadGeneration`); nil for a feed or a prefetch.
        public let load: Int?
        public let videoId: String?
        public internal(set) var problem: String?
        public internal(set) var hasBody = false
    }

    /// What was wrong with an answer.
    enum Problem: Sendable, Equatable, CustomStringConvertible {
        case noAnswer(String)
        case httpError
        /// HTTP 200 with an `error` object.
        case apiError(String)
        case unreadable(String)
        /// The answer held this many items and the parser found none.
        case gaveNothing(Int)
        /// The parser found items, but didn't understand everything: `ParseReport.notUnderstood`.
        case notUnderstood(String)

        var description: String {
            switch self {
            case .noAnswer(let reason): "no answer: \(reason)"
            case .httpError: "HTTP error"
            case .apiError(let message): "error object: \(message)"
            case .unreadable(let reason): "unreadable: \(reason)"
            case .gaveNothing(let items): "held \(items) items, parser found none"
            case .notUnderstood(let what): what
            }
        }
    }

    static let entryLimit = 200
    /// Bodies kept in memory for a problem only the parser notices (`report`).
    static let recentBodyLimit = 8

    private struct State {
        /// nil until the first use reads the entries an earlier run left.
        var entries: [Entry]?
        var recentBodies: [(id: Int, body: Data)] = []
        var unwrittenBodies: [(entry: Entry, body: Data)] = []
        var recordsEverything = false
        /// Writes the entries of the last moments together.
        var nextWrite: Task<Void, Never>?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    /// nil keeps the journal in memory (tests).
    private let folder: ResponseJournalFolder?
    /// How long entries without a problem wait to be written.
    private let pause: @Sendable () async -> Void

    init(
        folder: URL?, sizeLimit: Int = 20_000_000,
        pause: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(10)) }
    ) {
        self.folder = folder.map { ResponseJournalFolder(url: $0, sizeLimit: sizeLimit) }
        self.pause = pause
    }

    /// Settings → Playback Check → Record YouTube Answers: keeps every body, not only the broken.
    public var recordsEverything: Bool {
        get { state.withLock { $0.recordsEverything } }
        set { state.withLock { $0.recordsEverything = newValue } }
    }

    /// Oldest first.
    public var entries: [Entry] { withEntries { entries, _ in entries } }

    // MARK: - Recording

    /// A request that is about to go out; its outcome makes the entry.
    public struct Call: Sendable {
        fileprivate let journal: ResponseJournal
        fileprivate let endpoint: String
        fileprivate let client: String
        fileprivate let start = Date()
        fileprivate let load = LoadGeneration.current

        /// Any status but 2xx is a problem. Returns the entry's ID, for a later `report`.
        @discardableResult
        public func answered(status: Int, body: Data) -> Int {
            answered(status: status, body: body, problem: (200..<300).contains(status) ? nil : .httpError)
        }

        @discardableResult
        func answered(status: Int, body: Data, problem: Problem?) -> Int {
            journal.add(self, status: status, body: body, problem: problem)
        }

        public func failed(_ error: any Error) {
            let error = error as NSError
            journal.add(self, status: nil, body: Data(), problem: .noAnswer("\(error.domain) \(error.code)"))
        }
    }

    public func call(_ endpoint: String, client: String) -> Call {
        Call(journal: self, endpoint: endpoint, client: client)
    }

    @discardableResult
    private func add(_ call: Call, status: Int?, body: Data, problem: Problem?) -> Int {
        let added = withEntries { entries, state in
            var entry = Entry(
                id: (entries.last?.id ?? 0) + 1, time: call.start, endpoint: call.endpoint, client: call.client,
                status: status, bytes: body.count, milliseconds: Int(Date().timeIntervalSince(call.start) * 1000),
                load: call.load?.number, videoId: call.load?.videoId, problem: problem?.description)
            if !body.isEmpty, problem != nil || state.recordsEverything {
                entry.hasBody = true
                state.unwrittenBodies.append((entry, body))
            } else if !body.isEmpty {
                state.recentBodies = (state.recentBodies + [(entry.id, body)]).suffix(Self.recentBodyLimit)
            }
            entries = (entries + [entry]).suffix(Self.entryLimit)
            return entry
        }
        scheduleWrite(atOnce: added.hasBody || added.problem != nil)
        return added.id
    }

    /// The parser found the answer `id` broken: its body is kept after all. One is enough of those
    /// with the same `notUnderstood`: every answer of a feed has it until the parser is fixed, and
    /// they would push the other bodies out.
    func report(_ problem: Problem, for id: Int) {
        withEntries { entries, state in
            guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
            entries[index].problem = problem.description
            if case .notUnderstood = problem,
                entries.contains(where: { $0.hasBody && $0.problem == problem.description })
            {
                return
            }
            guard let recent = state.recentBodies.firstIndex(where: { $0.id == id }) else { return }
            entries[index].hasBody = true
            state.unwrittenBodies.append((entries[index], state.recentBodies.remove(at: recent).body))
        }
        scheduleWrite(atOnce: true)
    }

    // MARK: - Writing

    /// Each write replaces the whole file of entries, and one page can send dozens of requests. Only
    /// what went wrong can't wait: the app may be about to end.
    private func scheduleWrite(atOnce: Bool) {
        guard folder != nil else { return }
        if atOnce {
            Task(priority: .utility) { await write() }
            return
        }
        state.withLock { state in
            guard state.nextWrite == nil else { return }
            state.nextWrite = Task(priority: .utility) {
                await pause()
                self.state.withLock { $0.nextWrite = nil }
                await write()
            }
        }
    }

    var nextWrite: Task<Void, Never>? { state.withLock { $0.nextWrite } }  // internal for tests

    /// Writes what is new. Each call takes everything there is, so a late one has nothing left to do.
    func write() async {
        await folder?.write {
            self.withEntries { entries, state in
                defer { state.unwrittenBodies = [] }
                return (entries, state.unwrittenBodies)
            }
        }
    }

    private func withEntries<T: Sendable>(_ body: @Sendable (inout [Entry], inout State) -> T) -> T {
        state.withLock { state in
            var entries = state.entries ?? folder?.readEntries() ?? []
            defer { state.entries = entries }
            return body(&entries, &state)
        }
    }
}
