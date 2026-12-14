import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - NextInfoCommentsTokenTests
//
// The signed-in `/next` sends the TV and WEB requests together, and the WEB response's comments
// token is kept, so opening the comments doesn't fetch `/next` a third time.

private final class NextStubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var sent: [String] = []
    /// When set, the TV `/next` answers HTTP 503.
    nonisolated(unsafe) static var failsTV = false

    static func reset() {
        lock.withLock {
            sent = []
            failsTV = false
        }
    }
    /// "<client> <continuation or videoId>" per request, in order.
    static func requests() -> [String] { lock.withLock { sent } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let body = Self.jsonBody(of: request)
        let clientName = ((body["context"] as? [String: Any])?["client"] as? [String: Any])?["clientName"] as? String
        let subject = body["continuation"] as? String ?? body["videoId"] as? String ?? ""
        let failsTV = Self.lock.withLock {
            Self.sent.append("\(clientName ?? "?") \(subject)")
            return Self.failsTV
        }
        let status = failsTV && clientName == "TVHTML5" ? 503 : 200
        let response: [String: Any]
        if body["continuation"] != nil {
            response = [:]
        } else if clientName == "WEB" {
            response = [
                "engagementPanels": [
                    [
                        "engagementPanelSectionListRenderer": [
                            "panelIdentifier": "engagement-panel-comments-section",
                            "content": [
                                "continuationItemRenderer": [
                                    "continuationEndpoint": ["continuationCommand": ["token": "comments-token"]]
                                ]
                            ],
                        ]
                    ]
                ]
            ]
        } else {
            response = ["likeStatus": "LIKE"]
        }
        guard
            let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil),
            let data = try? JSONSerialization.data(withJSONObject: response)
        else { return }
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func jsonBody(of request: URLRequest) -> [String: Any] {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}

@Suite("Next info and the comments token", .serialized)
struct NextInfoCommentsTokenTests {

    private func makeAPI(token: String?) -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NextStubURLProtocol.self]
        NextStubURLProtocol.reset()
        return InnerTubeAPI(authToken: token, session: URLSession(configuration: config))
    }

    @Test("signed in: the TV and WEB /next both answer, and the comments token is kept")
    func signedInNextKeepsCommentsToken() async throws {
        let api = makeAPI(token: "tv-token")
        let info = try await api.fetchNextInfo(videoId: "vid")
        #expect(info.likeStatus == .like)
        #expect(info.commentsContinuation == "comments-token")
        #expect(Set(NextStubURLProtocol.requests()) == ["TVHTML5 vid", "WEB vid"])

        _ = try await api.fetchComments(videoId: "vid")
        #expect(NextStubURLProtocol.requests().dropFirst(2) == ["WEB comments-token"])
    }

    @Test("signed in: a failed TV /next keeps the WEB half")
    func failedTVNextKeepsWebParts() async throws {
        let api = makeAPI(token: "tv-token")
        NextStubURLProtocol.failsTV = true
        let info = try await api.fetchNextInfo(videoId: "vid")
        #expect(info.commentsContinuation == "comments-token")
        #expect(info.likeStatus == .none)
        #expect(info.isSubscribed == nil)
    }

    @Test("without an earlier /next, comments still fetch it first")
    func commentsFetchNextWhenNoToken() async throws {
        let api = makeAPI(token: nil)
        _ = try await api.fetchComments(videoId: "vid")
        #expect(NextStubURLProtocol.requests() == ["WEB vid", "WEB comments-token"])
    }
}
