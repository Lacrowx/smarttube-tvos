import Foundation
import Testing

@testable import SmartTubeCore

/// An atvloadly whose answers are keyed by "METHOD path"; anything else is a 404.
private final class FakeATVLoadly: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var replies: [String: String] = [:]
    nonisolated(unsafe) static var requests: [(call: String, body: String)] = []

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "192.168.1.5" else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let call = "\(request.httpMethod ?? "GET") \(url.path)"
        Self.requests.append((call, Self.body(of: request)))
        let reply = Self.replies[call]
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: reply == nil ? 404 : 200, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((reply ?? "Not Found").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession hands the body to a URLProtocol as a stream.
    private static func body(of request: URLRequest) -> String {
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = stream.read(&buffer, maxLength: buffer.count)
        return String(bytes: buffer.prefix(max(count, 0)), encoding: .utf8) ?? ""
    }
}

@Suite("ATVLoadlyClient", .serialized)
struct ATVLoadlyClientTests {

    private let session: URLSession
    private let client: ATVLoadlyClient
    private let update = AppUpdate(version: "6.1-beta.1", buildID: "881332277", sections: [])

    init() throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeATVLoadly.self]
        session = URLSession(configuration: configuration)
        client = ATVLoadlyClient(baseURL: try #require(URL(string: "http://192.168.1.5:5533")), session: session)
        FakeATVLoadly.requests = []
        FakeATVLoadly.replies = [:]
    }

    private func ok(_ data: String) -> String { #"{"code":200,"msg":"success","data":\#(data)}"# }

    private func app(
        _ id: Int, bundle: String = "com.lacrowx.smarttube", udid: String = "tv1", kind: String = "", url: String = "",
        filter: String = "", prerelease: Bool = false, autoUpdate: Bool = false
    ) -> String {
        let source = try? JSONSerialization.data(withJSONObject: [
            "kind": kind, "url": url, "filter": filter, "prerelease": prerelease, "auto_update": autoUpdate,
        ])
        let sourceJSON = source.flatMap { String(bytes: $0, encoding: .utf8) } ?? "{}"
        return
            #"{"ID":\#(id),"ipa_name":"SmartTube","udid":"\#(udid)","bundle_identifier":"\#(bundle)","source":\#(sourceJSON),"password":""}"#
    }

    /// SmartTube following this repository's releases.
    private func linkedApp(prerelease: Bool = false, autoUpdate: Bool = false) -> String {
        app(
            2, kind: "github", url: "lacrowx/SmartTube-tvOS", filter: ATVLoadlyClient.assetFilter,
            prerelease: prerelease, autoUpdate: autoUpdate)
    }

    private func linkBody(at index: Int) throws -> NSDictionary {
        try #require(
            JSONSerialization.jsonObject(with: Data(FakeATVLoadly.requests[index].body.utf8)) as? NSDictionary)
    }

    private func expectedLink(prerelease: Bool, autoUpdate: Bool) -> NSDictionary {
        [
            "kind": "github", "url": ProjectLinks.repository, "filter": ATVLoadlyClient.assetFilter,
            "prerelease": prerelease, "auto_update": autoUpdate,
        ]
    }

    private func installedApp() async throws -> ATVLoadlyClient.App {
        try await client.installedApp(bundleID: "com.lacrowx.smarttube.TEAM123456", tvAddress: "192.168.1.20")
    }

    // MARK: - Finding it

    @Test(
        "A typed address is completed",
        arguments: [
            ("192.168.1.5", "http://192.168.1.5:5533"), (" 192.168.1.5 ", "http://192.168.1.5:5533"),
            ("192.168.1.5:80", "http://192.168.1.5:80"), ("nas.local", "http://nas.local:5533"),
            ("https://tv.example.com/home", "https://tv.example.com"), ("192.168.1.", nil), ("", nil),
        ])
    func typedAddress(text: String, expected: String?) {
        #expect(ATVLoadlyClient.address(from: text)?.absoluteString == expected)
    }

    @Test("Every address of the TV's network is tried")
    func candidates() {
        let candidates = ATVLoadlyClient.candidates(near: "192.168.1.20").map(\.absoluteString)
        #expect(candidates.count == 254)
        #expect(candidates.contains("http://192.168.1.5:5533"))
    }

    @Test("It is found among addresses that don't answer")
    func find() async {
        FakeATVLoadly.replies = ["GET /api/apps": ok("[]")]
        let found = await ATVLoadlyClient.find(
            among: ATVLoadlyClient.candidates(near: "192.168.1.20"), session: session)
        #expect(found?.baseURL.absoluteString == "http://192.168.1.5:5533")
    }

    @Test("Another web server on that port isn't taken for it", arguments: ["<html></html>", #"{"data":[]}"#])
    func otherServer(reply: String) async {
        FakeATVLoadly.replies = ["GET /api/apps": reply]
        #expect(await ATVLoadlyClient.find(among: [client.baseURL], session: session) == nil)
    }

    // MARK: - Our app

    @Test("SmartTube is recognised by its bundle ID, with the signing team appended")
    func ownApp() async throws {
        FakeATVLoadly.replies = ["GET /api/apps": ok("[\(app(1, bundle: "com.other.app")),\(app(2))]")]
        #expect(try await installedApp().id == 2)
    }

    @Test("SmartTube isn't installed by it")
    func notInstalledByIt() async {
        FakeATVLoadly.replies = ["GET /api/apps": ok("[\(app(1, bundle: "com.lacrowx.smarttubeother"))]")]
        await #expect(throws: ATVLoadlyClient.Failure.notInstalledByIt) { try await installedApp() }
    }

    @Test("Of several Apple TVs, this one is told by its address")
    func severalTVs() async throws {
        FakeATVLoadly.replies = [
            "GET /api/apps": ok("[\(app(1, udid: "tv1")),\(app(2, udid: "tv2"))]"),
            "GET /api/devices": ok(
                #"[{"ip":"192.168.1.10","udid":"tv1"},{"ip":"192.168.1.20","udid":"tv2"}]"#),
        ]
        #expect(try await installedApp().id == 2)
    }

    @Test("Of several Apple TVs, none has this address")
    func unknownTV() async {
        FakeATVLoadly.replies = [
            "GET /api/apps": ok("[\(app(1, udid: "tv1")),\(app(2, udid: "tv2"))]"),
            "GET /api/devices": ok(#"[{"ip":"fe80::1","udid":"tv1"}]"#),
        ]
        await #expect(throws: ATVLoadlyClient.Failure.severalTVs) { try await installedApp() }
    }

    // MARK: - Updating

    @Test("The first update links SmartTube to its GitHub releases")
    func linksSource() async throws {
        FakeATVLoadly.replies = [
            "GET /api/apps": ok("[\(app(2))]"),
            "POST /api/apps/2/source": ok("{}"), "POST /api/apps/2/source/update": ok("{}"),
        ]
        try await client.startUpdate(of: installedApp(), to: update, channel: .stable)
        #expect(
            FakeATVLoadly.requests.map(\.call)
                == ["GET /api/apps", "POST /api/apps/2/source", "POST /api/apps/2/source/update"])
        #expect(try linkBody(at: 1) == expectedLink(prerelease: false, autoUpdate: false))
    }

    @Test("A linked SmartTube keeps its settings")
    func keepsSource() async throws {
        FakeATVLoadly.replies = [
            "GET /api/apps": ok("[\(linkedApp())]"), "POST /api/apps/2/source/update": ok("{}"),
        ]
        try await client.startUpdate(of: installedApp(), to: update, channel: .stable)
        #expect(FakeATVLoadly.requests.map(\.call) == ["GET /api/apps", "POST /api/apps/2/source/update"])
    }

    @Test("It is told which build to install")
    func namesBuild() async throws {
        FakeATVLoadly.replies = [
            "GET /api/apps": ok("[\(linkedApp())]"), "POST /api/apps/2/source/update": ok("{}"),
        ]
        try await client.startUpdate(of: installedApp(), to: update, channel: .stable)
        #expect(FakeATVLoadly.requests.last?.body == #"{"build_id":"881332277"}"#)
    }

    @Test(
        "Its record tells why this update failed",
        arguments: [
            ("881332277", "update failed: no device", "update failed: no device"),
            ("877618041", "update failed: no device", nil), ("881332277", "", nil), ("", "", nil),
        ])
    func failure(failedBuild: String, error: String, expected: String?) async throws {
        let record =
            #"{"ID":2,"bundle_identifier":"com.lacrowx.smarttube","source":{"failed_build_id":"\#(failedBuild)","check_error":"\#(error)"}}"#
        FakeATVLoadly.replies = ["GET /api/apps": ok("[\(record)]")]
        #expect(try await installedApp().failure(of: update) == expected)
    }

    @Test("Beta has it follow pre-releases too, keeping its own automatic updates")
    func followsBetas() async throws {
        FakeATVLoadly.replies = [
            "GET /api/apps": ok("[\(linkedApp(autoUpdate: true))]"), "POST /api/apps/2/source": ok("{}"),
        ]
        try await client.follow(.beta, app: installedApp())
        #expect(FakeATVLoadly.requests.map(\.call) == ["GET /api/apps", "POST /api/apps/2/source"])
        #expect(try linkBody(at: 1) == expectedLink(prerelease: true, autoUpdate: true))
    }

    @Test("Stable has it leave pre-releases again")
    func leavesBetas() async throws {
        FakeATVLoadly.replies = [
            "GET /api/apps": ok("[\(linkedApp(prerelease: true))]"), "POST /api/apps/2/source": ok("{}"),
        ]
        try await client.follow(.stable, app: installedApp())
        #expect(try linkBody(at: 1) == expectedLink(prerelease: false, autoUpdate: false))
    }

    @Test("A link from an older SmartTube is renewed, so that it also finds the betas' files")
    func renewsOldFilter() async throws {
        let old = app(2, kind: "github", url: ProjectLinks.repository, filter: #"(?i)^SmartTube-[0-9.]+\.ipa$"#)
        FakeATVLoadly.replies = ["GET /api/apps": ok("[\(old)]"), "POST /api/apps/2/source": ok("{}")]
        try await client.follow(.stable, app: installedApp())
        #expect(try linkBody(at: 1) == expectedLink(prerelease: false, autoUpdate: false))
    }

    @Test(
        "The filter picks SmartTube's releases and betas",
        arguments: [
            ("SmartTube-6.0.1.ipa", true), ("SmartTube-6.1-beta.2.ipa", true), ("smarttube-6.1.ipa", true),
            ("SmartTube-6.1-rc.1.ipa", false), ("SmartTube-6.1.ipa.zip", false), ("Other-6.1.ipa", false),
        ])
    func filter(name: String, matches: Bool) throws {
        let filter = try Regex(ATVLoadlyClient.assetFilter)
        #expect((try filter.wholeMatch(in: name) != nil) == matches)
    }

    @Test("Another source is left alone")
    func otherSource() async throws {
        FakeATVLoadly.replies = ["GET /api/apps": ok("[\(app(2, kind: "github", url: "someone/fork"))]")]
        let app = try await installedApp()
        await #expect(throws: ATVLoadlyClient.Failure.followsOtherSource("someone/fork")) {
            try await client.startUpdate(of: app, to: update, channel: .stable)
        }
    }

    @Test("A refusal carries its reason")
    func refused() async throws {
        FakeATVLoadly.replies = [
            "GET /api/apps": ok("[\(app(2))]"),
            "POST /api/apps/2/source": #"{"code":-1,"msg":"app is installing","data":null}"#,
        ]
        let app = try await installedApp()
        await #expect(throws: ATVLoadlyClient.Failure.refused("app is installing")) {
            try await client.startUpdate(of: app, to: update, channel: .stable)
        }
    }

    @Test("A version without source updates is too old")
    func outdated() async throws {
        FakeATVLoadly.replies = ["GET /api/apps": ok("[\(app(2))]")]
        let app = try await installedApp()
        await #expect(throws: ATVLoadlyClient.Failure.outdated) {
            try await client.startUpdate(of: app, to: update, channel: .stable)
        }
    }

    @Test("Installing, then done")
    func installing() async throws {
        FakeATVLoadly.replies = ["GET /api/apps": ok("[\(app(2))]"), "GET /api/apps/installing": ok("[\(app(2))]")]
        let app = try await installedApp()
        #expect(try await client.isInstalling(app))
        FakeATVLoadly.replies["GET /api/apps/installing"] = ok("[]")
        #expect(try await !client.isInstalling(app))
    }
}
