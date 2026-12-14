import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Fallback cascade")
struct FallbackCascadeTests {

    @Test("VisionOS, the two clients with its VP9 ladder, AndroidVR, iOS, then the Android progressive file")
    func order() {
        #expect(
            FallbackCascade.sources == [.visionOS, .iOSGoogleApp, .iOSProducer, .androidVR, .iOS, .androidProgressive])
    }

    @Test("a blocked-network answer stops the cascade; other errors do not")
    func blockedNetworkStops() {
        #expect(FallbackCascade.stopsCascade(APIError.ipBlocked("blocked")))
        #expect(!FallbackCascade.stopsCascade(APIError.unavailable("no stream")))
        #expect(!FallbackCascade.stopsCascade(URLError(.timedOut)))
    }

    @Test("only a network error earns a second pass, and only one")
    func secondPassOnlyAfterNetworkError() {
        #expect(FallbackCascade.isNetworkError(URLError(.notConnectedToInternet)))
        #expect(!FallbackCascade.isNetworkError(APIError.unavailable("no stream")))
        #expect(FallbackCascade.runsAnotherPass(after: 1, sawNetworkError: true))
        #expect(!FallbackCascade.runsAnotherPass(after: 1, sawNetworkError: false))
        #expect(!FallbackCascade.runsAnotherPass(after: FallbackCascade.maxPasses, sawNetworkError: true))
    }

    @Test("the retry text counts the passes that can actually run")
    func statusText() {
        #expect(FallbackCascade.statusMessage(pass: 1) == "Trying alternative sources\u{2026}")
        #expect(FallbackCascade.statusMessage(pass: 2) == "Retrying (2/2)\u{2026}")
    }
}

@Suite("Fallback source profiles and attempt labels")
struct FallbackSourceProfileTests {

    @Test("every source has a complete profile, with its own name", arguments: FallbackSource.allCases)
    func completeProfile(source: FallbackSource) {
        let profile = source.profile
        #expect(!profile.name.isEmpty)
        #expect(!profile.userAgent.isEmpty)
        switch profile.hls {
        case .asServed(let userAgent): #expect(!userAgent.isEmpty)
        case .codecFiltered(let userAgent, let maximumH264Height):
            #expect(!userAgent.isEmpty)
            #expect(maximumH264Height > 0)
        }
        let others = FallbackSource.allCases.filter { $0 != source }
        #expect(!others.map(\.profile.name).contains(profile.name))
    }

    @Test("every cascade client is a source, and only the last plays the progressive file")
    func cascadeCoversTheSources() {
        #expect(Set(FallbackCascade.sources.map(\.profile.name)) == Set(FallbackSource.allCases.map(\.profile.name)))
        #expect(FallbackCascade.sources.last?.profile.playsProgressiveFile == true)
        #expect(FallbackCascade.sources.dropLast().allSatisfy { !$0.profile.playsProgressiveFile })
    }

    @Test(
        "attempt labels match the device log's",
        arguments: [
            (StreamAttempt(.visionOS, .cascade(pass: 1)), "VisionOS[1]"),
            (StreamAttempt(.iOS, .cascade(pass: 2), .hls), "iOS[2]/HLS"),
            (StreamAttempt(.iOS, .cascade(pass: 1), .lateHLS), "iOS[1]/HLS-late"),
            (StreamAttempt(.androidVR, .cascade(pass: 1), .composition), "AndroidVR[1]"),
            (StreamAttempt(.androidProgressive, .cascade(pass: 1), .muxed), "Android[1]/muxed/muxed"),
            (StreamAttempt(.androidVR, .upgrade, .hls), "muxed→upgrade/AndroidVR/HLS"),
            (StreamAttempt(.iOS, .firstChoice), "iOS"),
            (StreamAttempt(.visionOS, .firstChoice, .av1), "VisionOS/AV1"),
        ])
    func labels(attempt: StreamAttempt, label: String) {
        #expect(attempt.description == label)
    }

    @Test("one client's attempts share its HLS variant cache entry, whatever the pass or method")
    func manifestCacheSource() {
        #expect(StreamAttempt(.iOS, .cascade(pass: 2), .hls).manifestCacheSource == "iOS")
        #expect(StreamAttempt(.iOS, .firstChoice, .lateHLS).manifestCacheSource == "iOS")
        #expect(StreamAttempt(.androidVR, .upgrade, .hls).manifestCacheSource == "AndroidVR")
        #expect(StreamAttempt(.visionOS, .cascade(pass: 1), .hls).manifestCacheSource != "iOS")
    }

    @Test("only AndroidVR is exempt from rqh=1, and only iOS answers are cached")
    func perClientFacts() {
        #expect(FallbackSource.allCases.filter(\.profile.exemptFromRqh) == [.androidVR])
        #expect(FallbackSource.allCases.filter(\.profile.cacheable) == [.iOS])
        #expect(FallbackSource.allCases.filter(\.profile.reusesLoadAnswer) == [.visionOS])
    }

    @Test(
        "the clients with VisionOS's ladder keep VP9 like VisionOS, and cap H.264 at 1080p without it",
        arguments: [FallbackSource.iOSGoogleApp, .iOSProducer])
    func vp9LadderClients(source: FallbackSource) {
        let vp9 = HLSPlaybackPolicy.resolve(source: source, isHLS: true, allowsVP9: true, allowsHDR: true)
        #expect(vp9.allowedVideoCodecs == ["avc1", "vp09.00", "vp09.02"])
        #expect(vp9.maximumHeight == nil)
        #expect(vp9.userAgent == source.profile.userAgent)
        let h264 = HLSPlaybackPolicy.resolve(source: source, isHLS: true)
        #expect(h264.allowedVideoCodecs == ["avc1"])
        #expect(h264.maximumHeight == 1080)
    }

    @Test("a late HLS playlist from the cache plays as iOS's, not as the asking client's")
    func lateHLSUsesTheIOSProfile() {
        let late = StreamAttempt(.visionOS, .cascade(pass: 1)).lateHLS
        #expect(late.source == .iOS)
        #expect(late.description == "iOS[1]/HLS-late")
        let policy = HLSPlaybackPolicy.resolve(source: late.source, isHLS: late.isHLS)
        #expect(policy.userAgent == InnerTubeClients.iOS.userAgent)
        #expect(!policy.filtersMasterManifest)
    }
}
