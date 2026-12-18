import Foundation
import Testing

@testable import SmartTubeCore

/// Answers the request to each host path with the test's own response; each test uses its own host.
private final class AnsweringURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: (status: Int, body: String)] = [:]

    static func answer(_ key: String, status: Int, body: String) {
        lock.withLock { answers[key] = (status, body) }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let key = request.value(forHTTPHeaderField: "X-Test") else { return }
        guard let answer = Self.lock.withLock({ Self.answers[key] }),
            let response = HTTPURLResponse(
                url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("Response journal")
struct ResponseJournalTests {
    private let folder = FileManager.default.temporaryDirectory.appending(
        path: "journal-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let body = Data(#"{"contents":{"visitorData":"SECRET","title":"Kept"}}"#.utf8)

    private func bodies() throws -> [String: String] {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return try files.filter { $0.pathExtension == "z" }.reduce(into: [:]) { result, file in
            let data = try (Data(contentsOf: file) as NSData).decompressed(using: .zlib)
            result[file.lastPathComponent] = String(bytes: data as Data, encoding: .utf8)
        }
    }

    /// An API whose requests all get `answer`; nil fails them.
    private func api(_ journal: ResponseJournal, status: Int = 200, answer: String?) -> InnerTubeAPI {
        let key = UUID().uuidString
        if let answer { AnsweringURLProtocol.answer(key, status: status, body: answer) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnsweringURLProtocol.self]
        configuration.httpAdditionalHeaders = ["X-Test": key]
        return InnerTubeAPI(authToken: "token", session: URLSession(configuration: configuration), journal: journal)
    }

    // MARK: What is kept

    @Test("a good answer leaves an entry without a body")
    func goodAnswer() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = ResponseJournal(folder: folder)
        LoadGeneration.$current.withValue(LoadGeneration(number: 7, videoId: "abcdefghijk")) {
            _ = journal.call("player", client: "TV").answered(status: 200, body: body)
        }
        await journal.write()

        let entry = try #require(journal.entries.first)
        #expect(entry.endpoint == "player")
        #expect(entry.client == "TV")
        #expect(entry.status == 200)
        #expect(entry.bytes == body.count)
        #expect(entry.load == 7)
        #expect(entry.videoId == "abcdefghijk")
        #expect(entry.problem == nil)
        #expect(try bodies().isEmpty)
    }

    @Test("a bad status keeps the answer, without its private parts")
    func badStatus() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = ResponseJournal(folder: folder)
        journal.call("account/accounts_list", client: "TV").answered(status: 403, body: body)
        await journal.write()

        let kept = try bodies()
        #expect(Array(kept.keys) == ["000001-account_accounts_list-TV.json.z"])
        let text = try #require(kept.values.first)
        #expect(text.contains("Kept"))
        #expect(!text.contains("SECRET"))
    }

    @Test("with recording on every answer is kept")
    func recordsEverything() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = ResponseJournal(folder: folder)
        journal.recordsEverything = true
        journal.call("browse", client: "WEB").answered(status: 200, body: body)
        await journal.write()

        #expect(try bodies().count == 1)
        #expect(journal.entries.first?.hasBody == true)
    }

    @Test("a problem the parser notices later still keeps the answer")
    func lateReport() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = ResponseJournal(folder: folder)
        let id = journal.call("browse", client: "TV").answered(status: 200, body: body)
        await journal.write()
        #expect(try bodies().isEmpty)

        journal.report(.gaveNothing(3), for: id)
        await journal.write()
        #expect(try bodies().count == 1)
        #expect(journal.entries.first?.problem == "held 3 items, parser found none")
    }

    // MARK: Limits

    @Test("the next run goes on after the entries of the last")
    func nextRun() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = ResponseJournal(folder: folder)
        first.call("browse", client: "TV").answered(status: 200, body: body)
        await first.write()

        let second = ResponseJournal(folder: folder)
        second.call("next", client: "TV").answered(status: 200, body: body)
        #expect(second.entries.map(\.id) == [1, 2])
        #expect(second.entries.map(\.endpoint) == ["browse", "next"])
    }

    @Test("only the last 200 entries stay")
    func entryLimit() {
        let journal = ResponseJournal(folder: nil)
        for _ in 0..<205 { journal.call("browse", client: "TV").answered(status: 200, body: body) }
        #expect(journal.entries.count == 200)
        #expect(journal.entries.first?.id == 6)
    }

    @Test("the oldest bodies go once the folder is over its limit")
    func sizeLimit() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = ResponseJournal(folder: folder, sizeLimit: 150)
        for _ in 0..<4 {
            journal.call("browse", client: "TV").answered(status: 500, body: body)
            await journal.write()
        }
        let kept = try bodies().keys.sorted()
        #expect(!kept.isEmpty && kept.count < 4)
        #expect(kept.last == "000004-browse-TV.json.z")
    }

    // MARK: What the API reports

    private let brokenFeed =
        #"{"contents":{"brandNewRenderer":{"items":[{"watch":{"videoId":"aaaaaaaaaaa"}},{"watch":{"videoId":"bbbbbbbbbbb"}}]}}}"#

    @Test("a feed whose items the parser doesn't know is reported, not just empty")
    func unknownItems() async throws {
        let journal = ResponseJournal(folder: nil)
        let feed = try await api(journal, answer: brokenFeed).fetchSubscriptions()
        #expect(feed.videos.isEmpty)
        #expect(journal.entries.map(\.problem) == ["held 2 items, parser found none"])
    }

    @Test("an empty feed is no problem")
    func emptyFeed() async throws {
        let journal = ResponseJournal(folder: nil)
        _ = try await api(journal, answer: #"{"contents":{}}"#).fetchHistory()
        #expect(journal.entries.map(\.problem) == [nil])
    }

    @Test("an error object in a 200 answer is recorded, and the answer still used")
    func errorObject() async throws {
        let journal = ResponseJournal(folder: nil)
        _ = try await api(journal, answer: #"{"error":{"message":"Nope"}}"#).fetchHistory()
        #expect(journal.entries.map(\.problem) == ["error object: Nope"])
    }

    @Test("a refused request and one without an answer are recorded")
    func failures() async {
        let journal = ResponseJournal(folder: nil)
        await #expect(throws: APIError.self) {
            try await api(journal, status: 500, answer: "{}").fetchHistory()
        }
        await #expect(throws: URLError.self) { try await api(journal, answer: nil).fetchHistory() }
        #expect(journal.entries.map(\.status) == [500, nil])
        #expect(journal.entries.map(\.problem) == ["HTTP error", "no answer: NSURLErrorDomain -1009"])
    }
}
