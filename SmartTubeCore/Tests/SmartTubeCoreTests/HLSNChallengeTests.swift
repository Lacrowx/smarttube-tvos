import Foundation
import Testing

@testable import SmartTubeCore

@Suite("HLSNChallenge")
struct HLSNChallengeTests {

    @Test func solvesTheQueryValueOfAdaptiveURLs() throws {
        let url = try #require(URL(string: "https://rr1.googlevideo.com/videoplayback?itag=401&n=abc&rqh=1"))
        #expect(HLSNChallenge.queryValue(in: url) == "abc")
        let solved = HLSNChallenge.solvingQueryValue(in: url, with: ["abc": "xyz"])
        #expect(HLSNChallenge.queryValue(in: solved) == "xyz")
        #expect(solved.absoluteString.contains("itag=401"))
        #expect(HLSNChallenge.solvingQueryValue(in: url, with: [:]) == url)
    }

    @Test func keepsTheSignaturesEncoding() throws {
        let url = try #require(
            URL(string: "https://rr1.googlevideo.com/videoplayback?sig=A%2BB%3D&n=abc&sparams=ei%2Cip"))
        #expect(
            HLSNChallenge.solvingQueryValue(in: url, with: ["abc": "x+z"]).absoluteString
                == "https://rr1.googlevideo.com/videoplayback?sig=A%2BB%3D&n=x%2Bz&sparams=ei%2Cip")
    }
}
