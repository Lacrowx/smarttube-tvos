import Foundation
import Testing

@testable import SmartTubeCore

@Suite("YouTube Studio for iOS manifest URL")
struct IOSProducerManifestTests {

    @Test("the codec set in the path becomes VisionOS's, and the rest of the URL stays")
    func rewritesCodecSet() throws {
        let served = try #require(
            URL(
                string:
                    "https://manifest.googlevideo.com/api/manifest/hls_variant/expire/1/ei/x/dover/11/sparams/expire,ei/sig/AB/file/index.m3u8"
            ))
        let rewritten = InnerTubeClients.IOSProducer.vp9ManifestURL(served)
        #expect(
            rewritten?.absoluteString
                == "https://manifest.googlevideo.com/api/manifest/hls_variant/expire/1/ei/x/dover/13/sparams/expire,ei/sig/AB/file/index.m3u8"
        )
    }

    @Test("a URL without a codec set is not rewritten")
    func noCodecSet() throws {
        let served = try #require(
            URL(string: "https://manifest.googlevideo.com/api/manifest/hls_variant/expire/1/file/index.m3u8"))
        #expect(InnerTubeClients.IOSProducer.vp9ManifestURL(served) == nil)
    }
}
