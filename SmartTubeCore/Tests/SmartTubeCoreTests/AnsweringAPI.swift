import Foundation
import Testing

@testable import SmartTubeCore

/// Answers each request with the response of the session it came from, told by a header.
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

/// An API whose requests all get `answer`; nil fails them.
func answeringAPI(_ journal: ResponseJournal, status: Int = 200, answer: String?) -> InnerTubeAPI {
    let key = UUID().uuidString
    if let answer { AnsweringURLProtocol.answer(key, status: status, body: answer) }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [AnsweringURLProtocol.self]
    configuration.httpAdditionalHeaders = ["X-Test": key]
    return InnerTubeAPI(authToken: "token", session: URLSession(configuration: configuration), journal: journal)
}

/// An API that answers every request with a fixture made by `just fixture`.
func answeringAPI(_ journal: ResponseJournal, fixture name: String) throws -> InnerTubeAPI {
    answeringAPI(journal, answer: try fixture(name))
}

func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8)
}
