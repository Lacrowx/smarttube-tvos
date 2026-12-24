import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - SignatureCipherTests

@Suite("Signature cipher")
struct SignatureCipherTests {

    private let raw =
        "s=AB%3DC%2BD&sp=sig&url=https%3A%2F%2Frr1---sn.googlevideo.com%2Fvideoplayback%3Fitag%3D399%26n%3Dxyz"

    @Test("Parses the URL, the scrambled signature and its parameter")
    func parse() throws {
        let cipher = try #require(SignatureCipher(queryString: raw))
        #expect(cipher.url.absoluteString == "https://rr1---sn.googlevideo.com/videoplayback?itag=399&n=xyz")
        #expect(cipher.signature == "AB=C+D")
        #expect(cipher.parameter == "sig")
    }

    @Test("Without sp the parameter is \"signature\"; without s there is no cipher")
    func defaults() {
        #expect(SignatureCipher(queryString: "s=abc&url=https%3A%2F%2Fx.test%2Fv%3Fa%3D1")?.parameter == "signature")
        #expect(SignatureCipher(queryString: "url=https%3A%2F%2Fx.test%2Fv") == nil)
    }

    @Test("Text that isn't valid percent-encoding doesn't crash the parse")
    func malformed() {
        for text in ["s=ab%zz&url=https%3A%2F%2Fx.test%2Fv", "s=a b&url=https%3A%2F%2Fx.test%2Fv", "s=é%&url=%"] {
            _ = SignatureCipher(queryString: text)
        }
        #expect(SignatureCipher(queryString: "s=abc&url=https%3A%2F%2Fx.test%2Fv")?.signature == "abc")
    }

    @Test("The solved signature is appended, with + and = encoded")
    func solvedURL() throws {
        let cipher = try #require(SignatureCipher(queryString: raw))
        let url = try #require(cipher.url(solving: "q+r=s/t"))
        #expect(url.absoluteString.hasSuffix("&n=xyz&sig=q%2Br%3Ds%2Ft"))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.first { $0.name == "sig" }?.value == "q+r=s/t")
    }

    @Test("Solving fills the scrambled formats' URLs; their n can be solved next")
    func solvingPlayerInfo() throws {
        let cipher = try #require(SignatureCipher(queryString: raw))
        let info = PlayerInfo(
            video: Video(id: "v", title: "", channelTitle: ""),
            formats: [
                VideoFormat(
                    label: "1080p", width: 1920, height: 1080, fps: 30, mimeType: "video/mp4", signatureCipher: cipher),
                VideoFormat(
                    label: "720p", width: 1280, height: 720, fps: 30, mimeType: "video/mp4",
                    url: URL(string: "https://x.test/v?n=abc")),
            ],
            hlsURL: nil, dashURL: nil, captionTracks: [], trackingURLs: nil, endCards: [])
        #expect(info.signatureChallenges == ["AB=C+D"])
        #expect(info.nChallenges == ["abc"])

        let solved = info.solvingSignatures(["AB=C+D": "solved"])
        #expect(solved.formats[0].signatureCipher == nil)
        #expect(solved.formats[0].url?.absoluteString.hasSuffix("&sig=solved") == true)
        #expect(Set(solved.nChallenges) == ["abc", "xyz"])
        #expect(solved.signatureChallenges.isEmpty)
    }

    @Test("A copy of a live stream's answer is still live")
    func copiesStayLive() {
        var info = PlayerInfo(
            video: Video(id: "v", title: "", channelTitle: ""), formats: [], hlsURL: nil, dashURL: nil,
            captionTracks: [], trackingURLs: nil, endCards: [])
        info.isLiveNow = true
        #expect(info.solvingSignatures([:]).isLiveNow)
        #expect(info.solvingNChallenges([:]).isLiveNow)
        #expect(info.droppingFormats(at: []).isLiveNow)
    }

    @Test("Dropping refused files keeps the others and formats without a URL")
    func droppingFormats() throws {
        let refused = try #require(URL(string: "https://x.test/top"))
        let info = PlayerInfo(
            video: Video(id: "v", title: "", channelTitle: ""),
            formats: [
                VideoFormat(label: "1080p", width: 1920, height: 1080, fps: 30, mimeType: "video/mp4", url: refused),
                VideoFormat(
                    label: "720p", width: 1280, height: 720, fps: 30, mimeType: "video/mp4",
                    url: URL(string: "https://x.test/720")),
                VideoFormat(label: "480p", width: 854, height: 480, fps: 30, mimeType: "video/mp4"),
            ],
            hlsURL: nil, dashURL: nil, captionTracks: [], trackingURLs: nil, endCards: [])
        #expect(info.droppingFormats(at: [refused]).formats.map(\.label) == ["720p", "480p"])
    }
}
