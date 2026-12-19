import Foundation
import Testing

@testable import SmartTubeCore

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

    @Test("one answer is enough of those whose parser didn't understand the same")
    func sameReportTwice() {
        let journal = ResponseJournal(folder: nil)
        for what in ["unknown: aRenderer", "unknown: aRenderer", "unknown: bRenderer"] {
            let id = journal.call("browse", client: "TV").answered(status: 200, body: body)
            journal.report(.notUnderstood(what), for: id)
        }
        #expect(journal.entries.map(\.problem) == ["unknown: aRenderer", "unknown: aRenderer", "unknown: bRenderer"])
        #expect(journal.entries.map(\.hasBody) == [true, false, true])
    }

    @Test("entries without a problem are written together, after a while")
    @MainActor
    func writesTogether() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let gate = Gate()
        let journal = ResponseJournal(folder: folder, pause: { await gate.wait() })
        for _ in 0..<3 { journal.call("browse", client: "TV").answered(status: 200, body: body) }
        let write = try #require(journal.nextWrite)
        await waitForTasks { gate.waiting == 1 }
        #expect(gate.waiting == 1)
        #expect(!FileManager.default.fileExists(atPath: folder.path))

        gate.release(0)
        await write.value
        #expect(ResponseJournal(folder: folder).entries.count == 3)
        #expect(journal.nextWrite == nil)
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
        let feed = try await answeringAPI(journal, answer: brokenFeed).fetchSubscriptions()
        #expect(feed.videos.isEmpty)
        #expect(journal.entries.map(\.problem) == ["held 2 items, parser found none"])
    }

    @Test("an unknown card between known ones is reported, and the known ones still shown")
    func unknownCard() async throws {
        let answer = #"""
            {"contents": [
                {"videoRenderer": {"videoId": "a", "title": {"simpleText": "A"}, "thumbnail": {"thumbnails": [{"url": "https://i/a"}]}}},
                {"newCardViewModel": {"videoId": "b", "image": {"sources": [{"url": "https://i/b"}]}}}
            ]}
            """#
        let journal = ResponseJournal(folder: nil)
        let feed = try await answeringAPI(journal, answer: answer).fetchHistory()
        #expect(feed.videos.map(\.id) == ["a"])
        #expect(journal.entries.map(\.problem) == ["unknown: newCardViewModel"])
    }

    @Test("an empty feed is no problem")
    func emptyFeed() async throws {
        let journal = ResponseJournal(folder: nil)
        _ = try await answeringAPI(journal, answer: #"{"contents":{}}"#).fetchHistory()
        #expect(journal.entries.map(\.problem) == [nil])
    }

    @Test("an error object in a 200 answer is recorded, and the answer still used")
    func errorObject() async throws {
        let journal = ResponseJournal(folder: nil)
        _ = try await answeringAPI(journal, answer: #"{"error":{"message":"Nope"}}"#).fetchHistory()
        #expect(journal.entries.map(\.problem) == ["error object: Nope"])
    }

    @Test("a refused request and one without an answer are recorded")
    func failures() async {
        let journal = ResponseJournal(folder: nil)
        await #expect(throws: APIError.self) {
            try await answeringAPI(journal, status: 500, answer: "{}").fetchHistory()
        }
        await #expect(throws: URLError.self) { try await answeringAPI(journal, answer: nil).fetchHistory() }
        #expect(journal.entries.map(\.status) == [500, nil])
        #expect(journal.entries.map(\.problem) == ["HTTP error", "no answer: NSURLErrorDomain -1009"])
    }
}
