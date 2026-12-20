import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Search suggestions")
struct SearchSuggestionsTests {

    private func suggestions(status: Int = 200, answer: String) async throws -> [String] {
        try await answeringAPI(ResponseJournal(folder: nil), status: status, answer: answer).fetchSearchSuggestions(
            query: "cat")
    }

    @Test("come from the array inside the callback")
    func parsed() async throws {
        let answer = #"window.google.ac.h(["cat",[["cats",0,[]],["cat videos",0,[]]]])"#
        #expect(try await suggestions(answer: answer) == ["cats", "cat videos"])
    }

    @Test("brackets in the wrong order give none")
    func bracketsReversed() async throws {
        #expect(try await suggestions(answer: "] error [").isEmpty)
    }

    @Test("a refused request fails")
    func refused() async {
        await #expect(throws: APIError.self) { try await suggestions(status: 429, answer: #"["cat",[["x"]]]"#) }
    }
}
