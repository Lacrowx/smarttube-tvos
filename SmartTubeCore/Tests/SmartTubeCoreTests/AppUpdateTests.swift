import Foundation
import Testing

@testable import SmartTubeCore

/// Answers every request with status 503 and a list of releases newer than any installed version.
private final class UnavailableURLProtocol: URLProtocol, @unchecked Sendable {
    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil)
        else { return }
        let body = #"[{"tag_name":"99.0","assets":[{"id":1,"name":"SmartTube.ipa"}]}]"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("AppUpdate")
struct AppUpdateTests {

    @Test("An error status is an error, whatever its body holds")
    func errorStatusThrows() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UnavailableURLProtocol.self]
        await #expect(throws: URLError.self) {
            try await AppUpdate.fetch(
                installedVersion: "5.8", channel: .beta, session: URLSession(configuration: config))
        }
    }

    private func releaseJSON(
        _ tag: String, notes: String? = nil, files: [String] = ["SmartTube-5.9.ipa"], firstFileID: Int = 1,
        draft: Bool = false
    ) -> [String: Any] {
        let assets = files.enumerated().map { ["id": firstFileID + $0.offset, "name": $0.element] as [String: Any] }
        return ["tag_name": tag, "assets": assets, "body": notes ?? NSNull(), "draft": draft]
    }

    private func release(_ tag: String, notes: String? = nil, files: [String] = ["SmartTube-5.9.ipa"]) throws -> Data {
        try JSONSerialization.data(withJSONObject: releaseJSON(tag, notes: notes, files: files))
    }

    private func newest(of releases: [[String: Any]], installed: String) throws -> AppUpdate? {
        try AppUpdate.newest(
            inGitHubReleases: JSONSerialization.data(withJSONObject: releases), installedVersion: installed)
    }

    @Test(
        "A version is newer by its numbers, not its spelling, and after its betas",
        arguments: [
            ("5.9", "5.8", true), ("5.10", "5.9", true), ("6.0", "5.9", true), ("5.8.1", "5.8", true),
            ("5.8", "5.8", false), ("5.8.0", "5.8", false), ("5.8", "5.8.0", false), ("5.7", "5.8", false),
            ("v6.1-beta.1", "6.0.1", true), ("6.1-beta.10", "6.1-beta.9", true), ("6.1", "6.1-beta.3", true),
            ("6.1-beta.3", "6.1", false), ("6.1-beta.2", "6.1-beta.2", false), ("6.0.1", "6.1-beta.1", false),
        ])
    func newer(version: String, installed: String, expected: Bool) throws {
        let isNewer = try #require(ReleaseVersion(version)) > #require(ReleaseVersion(installed))
        #expect(isNewer == expected)
    }

    @Test("Only release tags are versions", arguments: ["", "v", "6.x", "6..1", "6.1-beta", "6.1-rc.1", "-1.0"])
    func notAVersion(text: String) {
        #expect(ReleaseVersion(text) == nil)
    }

    @Test("A version reads as written, without the tag's v")
    func spelling() {
        #expect(ReleaseVersion("v6.1-beta.2")?.description == "6.1-beta.2")
    }

    @Test("Betas get the newest release, beta or not")
    func newestRelease() throws {
        let releases = [releaseJSON("v6.1-beta.2"), releaseJSON("v6.0.1"), releaseJSON("v6.1-beta.1")]
        #expect(try newest(of: releases, installed: "6.0.1")?.version == "6.1-beta.2")
        let released = [releaseJSON("v6.1")] + releases
        #expect(try newest(of: released, installed: "6.1-beta.2")?.version == "6.1")
    }

    @Test("An update names its own .ipa, whatever the order of GitHub's list and of the files")
    func namesBuild() throws {
        let releases = [
            releaseJSON("v6.0.1", firstFileID: 10),
            releaseJSON("v6.1-beta.1", files: ["notes.txt", "SmartTube-6.1-beta.1.ipa"], firstFileID: 20),
            releaseJSON("v6.0", firstFileID: 30),
        ]
        let update = try #require(try newest(of: releases, installed: "6.0.1"))
        #expect(update.version == "6.1-beta.1")
        #expect(update.buildID == "21")
    }

    @Test("Betas skip drafts and releases without an .ipa")
    func unfinishedReleases() throws {
        let releases = [
            releaseJSON("v6.1-beta.3", draft: true), releaseJSON("v6.1-beta.2", files: []),
            releaseJSON("v6.1-beta.1"),
        ]
        #expect(try newest(of: releases, installed: "6.0.1")?.version == "6.1-beta.1")
        #expect(try newest(of: releases, installed: "6.1-beta.1") == nil)
    }

    @Test("A newer release is an update")
    func newerRelease() throws {
        #expect(try AppUpdate(gitHubRelease: release("v5.9"), installedVersion: "5.8")?.version == "5.9")
    }

    @Test("The installed release is no update")
    func sameRelease() throws {
        #expect(try AppUpdate(gitHubRelease: release("v5.8"), installedVersion: "5.8") == nil)
    }

    @Test("A release whose .ipa isn't attached yet is no update")
    func releaseWithoutFile() throws {
        let data = try release("v5.9", files: ["notes.txt"])
        #expect(try AppUpdate(gitHubRelease: data, installedVersion: "5.8") == nil)
    }

    @Test("An error response from GitHub throws")
    func errorResponse() {
        #expect(throws: (any Error).self) {
            try AppUpdate(gitHubRelease: Data(#"{"message": "rate limit exceeded"}"#.utf8), installedVersion: "5.8")
        }
    }

    @Test("The paragraph that opens the notes is the summary, with Markdown removed")
    func summary() throws {
        let notes = "\r\nBrings **end cards** and\r\nfixes scrubbing.\r\n\r\nMore text\r\n\r\n### New\r\n- One\r\n"
        let update = try #require(
            try AppUpdate(gitHubRelease: release("v5.9", notes: notes), installedVersion: "5.8"))
        #expect(update.summary == "Brings end cards and fixes scrubbing.")
        #expect(update.sections == [.init(title: "New", changes: ["One"])])
    }

    @Test(
        "Notes that start with a heading or a list have no summary",
        arguments: ["", "### Added\n- One", "- One", "* One"])
    func noSummary(notes: String) {
        #expect(AppUpdate.summary(ofNotes: notes) == nil)
    }

    @Test("Release notes become sections, with wrapped lines joined and Markdown removed")
    func notes() {
        let notes = """
            ### Added
            - Related tab in the player: swipe down during playback to see the video's related videos and
              play one in the same player. Contributed by [lupomancer](https://github.com/lupomancer)
            - **Second** thing

            ### Empty

            ### Fixed
            - A fix
            """
        #expect(
            AppUpdate.sections(ofNotes: notes) == [
                .init(
                    title: "Added",
                    changes: [
                        "Related tab in the player: swipe down during playback to see the video's related videos and play one in the same player. Contributed by lupomancer",
                        "Second thing",
                    ]),
                .init(title: "Fixed", changes: ["A fix"]),
            ])
    }

    @Test("The links to pull requests, commits and issues at the end of a change are left out")
    func references() {
        let repo = "https://github.com/Lacrowx/smarttube-tvos"
        let notes = """
            ### Fixed
            - Play Next plays next
              ([d36c39b](\(repo)/commit/d36c39b),
              closes [#21](\(repo)/issues/21))
            - Up skips to the next chapter ([#8](\(repo)/pull/8))
            - Comments show beside the video. Contributed by [dmarjoram](https://github.com/dmarjoram)
              ([#30](\(repo)/pull/30))
            - Subscribe from the More menu (signed in)
            """
        #expect(
            AppUpdate.sections(ofNotes: notes) == [
                .init(
                    title: "Fixed",
                    changes: [
                        "Play Next plays next",
                        "Up skips to the next chapter",
                        "Comments show beside the video. Contributed by dmarjoram",
                        "Subscribe from the More menu (signed in)",
                    ])
            ])
    }

    @Test("Windows line ends in notes edited on GitHub")
    func windowsLineEnds() {
        #expect(
            AppUpdate.sections(ofNotes: "### Added\r\n- One\r\n- Two\r\n")
                == [.init(title: "Added", changes: ["One", "Two"])])
    }
}
