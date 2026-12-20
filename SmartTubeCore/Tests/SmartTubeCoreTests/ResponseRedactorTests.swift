import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Response redactor")
struct ResponseRedactorTests {
    private func redacted(_ json: String) throws -> [String: Any] {
        let data = ResponseRedactor.redact(Data(json.utf8))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test(
        "stream and tracking URLs lose the IP address, signatures and session, and keep the rest",
        arguments: [
            (
                "https://r1.googlevideo.com/videoplayback?ip=203.0.113.7&itag=22&sig=AB%3D%3D&lsig=CD&c=IOS",
                "https://r1.googlevideo.com/videoplayback?ip=removed&itag=22&sig=removed&lsig=removed&c=IOS"
            ),
            (
                "https://r1.googlevideo.com/videoplayback?ip=2001%3Adb8%3A%3A1&itag=22",
                "https://r1.googlevideo.com/videoplayback?ip=removed&itag=22"
            ),
            (
                "https://manifest.googlevideo.com/api/manifest/hls_variant/ei/EVENT/ip/2001:db8::1/sig/AB/file/index.m3u8",
                "https://manifest.googlevideo.com/api/manifest/hls_variant/ei/removed/ip/removed/sig/removed/file/index.m3u8"
            ),
            (
                "s=SIGNATURE&sp=sig&url=https%3A%2F%2Fr1.googlevideo.com%2Fvideoplayback%3Fip%3D203.0.113.7%26itag%3D22",
                "s=removed&sp=sig&url=https%3A%2F%2Fr1.googlevideo.com%2Fvideoplayback%3Fip%3Dremoved%26itag%3D22"
            ),
            (
                "https://s.youtube.com/api/stats/watchtime?docid=abcdefghijk&ei=EVENT&vm=MONITOR&of=OF",
                "https://s.youtube.com/api/stats/watchtime?docid=abcdefghijk&ei=removed&vm=removed&of=removed"
            ),
        ])
    func urls(original: String, expected: String) {
        #expect(ResponseRedactor.redact(original) == expected)
    }

    @Test("ordinary text and version numbers stay")
    func ordinaryText() {
        for text in [
            "12:34", "1:02:03", "Swift::Array", "Note: new", "2.20261201.00.00", "Cats & dogs = fun", "1.2M views",
            "/watch?v=abcdefghijk", "100%",
        ] {
            #expect(ResponseRedactor.redact(text) == text)
        }
    }

    @Test(
        "an IP address in a text goes too",
        arguments: [
            ("Your IP: 203.0.113.7", "Your IP: removed"),
            ("Your IP: 2001:db8::1, sorry", "Your IP: removed, sorry"),
            ("2001:0db8:85a3:0000:0000:8a2e:0370:7334", "removed"),
        ])
    func addresses(original: String, expected: String) {
        #expect(ResponseRedactor.redact(original) == expected)
    }

    @Test("the viewer's age and gender go from tracking URLs")
    func ageAndGender() {
        #expect(
            ResponseRedactor.redact("https://s.youtube.com/api/stats/qoe?docid=abcdefghijk&uga=SECRET")
                == "https://s.youtube.com/api/stats/qoe?docid=abcdefghijk&uga=removed")
    }

    @Test("the account's name above the list of accounts goes")
    func accountHeader() throws {
        let json = try redacted(
            #"{"header":{"googleAccountHeaderRenderer":{"name":{"simpleText":"SECRET"}}},"accountItem":{"name":"SECRET"},"name":"Kept"}"#
        )
        #expect(!String(describing: json).contains("SECRET"))
        #expect(json["name"] as? String == "Kept")
    }

    @Test("a long token, as player answers hold, takes no time", .timeLimit(.minutes(1)))
    func longToken() {
        let token = "token=" + String(repeating: "Ab3-", count: 50_000)
        #expect(ResponseRedactor.redact(token) == token)
    }

    @Test("session IDs go, wherever they are named")
    func sessionIDs() throws {
        let json = try redacted(
            #"{"responseContext":{"visitorData":"SECRET","serviceTrackingParams":[{"params":[{"key":"visitor_data","value":"SECRET"},{"key":"c","value":"TVHTML5"}]}]},"datasyncId":"SECRET","updatedVisitorData":"SECRET","consent":"https://example.com/?hl=en&vd=SECRET"}"#
        )
        let text = String(describing: json)
        #expect(!text.contains("SECRET"))
        #expect(text.contains("TVHTML5"))
    }

    @Test("the account's name, handle, picture and e-mail go, whatever their shape")
    func account() throws {
        let json = try redacted(
            #"{"accountItem":{"accountName":{"runs":[{"text":"SECRET"}]},"accountByline":{"simpleText":"SECRET"},"channelHandle":{"simpleText":"SECRET"},"accountPhoto":{"thumbnails":[{"url":"https://example.com/SECRET","width":48}]},"isSelected":true},"note":"write to someone@example.com"}"#
        )
        let text = String(describing: json)
        #expect(!text.contains("SECRET"))
        #expect(json["note"] as? String == "write to removed")
        #expect((json["accountItem"] as? [String: Any])?["isSelected"] as? Bool == true)
    }

    @Test("the tokens that switch to an account go, also under names made longer")
    func accountTokens() throws {
        let json = try redacted(
            #"{"selectActiveIdentityEndpoint":{"supportedTokens":[{"pageIdToken":{"pageId":"SECRET"}},{"accountStateToken":{"hasChannel":true,"obfuscatedGaiaId":"SECRET"}},{"offlineCacheKeyToken":{"clientCacheKey":"SECRET"}},{"accountSigninToken":{"signinUrl":"/signin?pageid=SECRET&next=%2F"}},{"datasyncIdToken":{"datasyncIdToken":"SECRET"}}]},"datasyncIdToken":"SECRET","clientCacheKey":"SECRET","signinUrl":"https://www.youtube.com/signin?feature=x&pageid=SECRET&next=%2F"}"#
        )
        #expect(!String(describing: json).contains("SECRET"))
        #expect(json["signinUrl"] as? String == "https://www.youtube.com/signin?feature=x&pageid=removed&next=%2F")
    }

    @Test("an answer that is no JSON is cleaned as text")
    func notJSON() {
        let data = ResponseRedactor.redact(Data("<p>Your IP: 203.0.113.7</p>".utf8))
        #expect(String(bytes: data, encoding: .utf8) == "<p>Your IP: removed</p>")
    }
}
