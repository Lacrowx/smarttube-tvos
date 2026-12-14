import Foundation
import Testing

@testable import SmartTubeCore

@Suite("AppUpdate")
struct AppUpdateTests {

    private func release(_ tag: String, notes: String? = nil, files: [String] = ["SmartTube-5.9.ipa"]) throws -> Data {
        var json: [String: Any] = ["tag_name": tag, "assets": files.map { ["name": $0] }]
        json["body"] = notes ?? NSNull()
        return try JSONSerialization.data(withJSONObject: json)
    }

    @Test(
        "A version is newer by its numbers, not its spelling",
        arguments: [
            ("5.9", "5.8", true), ("5.10", "5.9", true), ("6.0", "5.9", true), ("5.8.1", "5.8", true),
            ("5.8", "5.8", false), ("5.8.0", "5.8", false), ("5.8", "5.8.0", false), ("5.7", "5.8", false),
        ])
    func newer(version: String, installed: String, expected: Bool) {
        #expect(AppUpdate.isVersion(version, newerThan: installed) == expected)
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
