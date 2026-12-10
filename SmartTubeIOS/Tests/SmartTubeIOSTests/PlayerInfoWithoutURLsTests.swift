import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - iOS answers without stream URLs
//
// YouTube answers the iOS client "OK" for some videos but lists formats without any URL.
// The load then continues with the VisionOS answer, which still has them.

private final class PlayerStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var answer: [String: Any] = [:]

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
            let body = try? JSONSerialization.data(withJSONObject: Self.answer),
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("Player answers without stream URLs", .serialized)
struct PlayerInfoWithoutURLsTests {

    private let withoutURLs: [String: Any] = [
        "playabilityStatus": ["status": "OK"],
        "streamingData": [
            "serverAbrStreamingUrl": "https://example.com/abr",
            "adaptiveFormats": [["itag": 137, "mimeType": "video/mp4; codecs=\"avc1.640028\"", "height": 1080]],
        ],
    ]
    private let visionOSInfo = PlayerInfo(
        video: Video(id: "v", title: "T", channelTitle: "C"), formats: [],
        hlsURL: URL(string: "https://example.com/visionos.m3u8"), dashURL: nil, captionTracks: [], trackingURLs: nil,
        endCards: [])

    private func makeAPI(answering answer: [String: Any]) -> InnerTubeAPI {
        PlayerStubURLProtocol.answer = answer
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlayerStubURLProtocol.self]
        return InnerTubeAPI(authToken: nil, session: URLSession(configuration: config))
    }

    @Test("uses the VisionOS answer when the iOS one has no URLs")
    func usesVisionOS() async throws {
        let api = makeAPI(answering: withoutURLs)
        let visionOS = visionOSInfo
        let result = try await api.fetchPlayerInfo(videoId: "v", withoutURLs: { .success(visionOS) })
        #expect(result.isVisionOS)
        #expect(result.info.hlsURL == visionOS.hlsURL)
    }

    @Test("keeps the iOS answer when it has a stream")
    func keepsIOS() async throws {
        let api = makeAPI(answering: [
            "playabilityStatus": ["status": "OK"],
            "streamingData": ["hlsManifestUrl": "https://example.com/ios.m3u8"],
        ])
        let visionOS = visionOSInfo
        let result = try await api.fetchPlayerInfo(videoId: "v", withoutURLs: { .success(visionOS) })
        #expect(!result.isVisionOS)
        #expect(result.info.hlsURL?.lastPathComponent == "ios.m3u8")
    }

    @Test("passes on a network block VisionOS ran into")
    func reportsBlock() async {
        let api = makeAPI(answering: withoutURLs)
        await #expect {
            _ = try await api.fetchPlayerInfo(videoId: "v", withoutURLs: { .failure(APIError.ipBlocked("blocked")) })
        } throws: { error in
            if case APIError.ipBlocked = error { true } else { false }
        }
    }

    @Test("reports the missing URLs when VisionOS fails for another reason")
    func reportsMissingURLs() async {
        let api = makeAPI(answering: withoutURLs)
        await #expect {
            _ = try await api.fetchPlayerInfo(videoId: "v", withoutURLs: { .failure(APIError.httpError(500)) })
        } throws: { ($0 as? APIError)?.isMissingStreamURLs == true }
    }

    @Test("doesn't replace the error of a video that really is unavailable")
    func keepsUnavailable() async {
        let api = makeAPI(answering: ["playabilityStatus": ["status": "ERROR", "reason": "Private video"]])
        let visionOS = visionOSInfo
        await #expect {
            _ = try await api.fetchPlayerInfo(videoId: "v", withoutURLs: { .success(visionOS) })
        } throws: { $0.localizedDescription == "Private video" }
    }
}
