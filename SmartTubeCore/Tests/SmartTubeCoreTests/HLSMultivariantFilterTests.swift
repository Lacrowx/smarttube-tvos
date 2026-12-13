import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - HLSMultivariantFilterTests
//
// `filterHLSMasterManifest` must never hand AVPlayer a master without variants, and must leave
// one default audio rendition per group: the original.

@Suite("HLS master filter")
struct HLSMultivariantFilterTests {

    private let multivariant = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="German",DEFAULT=YES,URI="https://example.invalid/de.m3u8",YT-EXT-XTAGS="dubbed"
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="English original",DEFAULT=NO,URI="https://example.invalid/en.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=20000000,CODECS="vp09.00.51.08,mp4a.40.2",RESOLUTION=3840x2160,AUDIO="a"
        https://example.invalid/2160.m3u8
        """

    @Test func keepsTheInputWhenNoVariantSurvives() {
        let noCodec = filterHLSMasterManifest(multivariant, maximumHeight: nil, allowedVideoCodecs: ["avc1"])
        let tooTall = filterHLSMasterManifest(multivariant, maximumHeight: 1080, allowedVideoCodecs: ["vp09.00"])
        #expect(noCodec == multivariant)
        #expect(tooTall == multivariant)
    }

    @Test func onlyTheOriginalStaysDefault() {
        let filtered = filterHLSMasterManifest(multivariant, maximumHeight: nil, allowedVideoCodecs: ["vp09.00"])
        let media = filtered.components(separatedBy: "\n").filter { $0.hasPrefix("#EXT-X-MEDIA:") }
        #expect(media.count == 2)
        #expect(media[0].contains("NAME=\"German\"") && media[0].contains("DEFAULT=NO"))
        #expect(media[1].contains("NAME=\"English original\"") && media[1].contains("DEFAULT=YES"))
    }

    @Test func groupsWithoutAnOriginalKeepTheirDefault() {
        let other = multivariant.replacingOccurrences(of: "English original", with: "English")
        let filtered = filterHLSMasterManifest(other, maximumHeight: nil, allowedVideoCodecs: ["vp09.00"])
        #expect(filtered.contains("NAME=\"German\",DEFAULT=YES"))
    }
}
