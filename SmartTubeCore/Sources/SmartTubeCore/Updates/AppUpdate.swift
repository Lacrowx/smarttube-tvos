import Foundation

public enum ProjectLinks {
    public static let repository = "Lacrowx/smarttube-tvos"
    public static let page = "https://github.com/\(repository)"
    public static let updateGuide = "\(page)#updates"
    public static let latestRelease = "https://api.github.com/repos/\(repository)/releases/latest"
    /// Newest first, betas included.
    public static let releases = "https://api.github.com/repos/\(repository)/releases?per_page=20"
}

/// A release that is newer than the running app.
public struct AppUpdate: Equatable, Sendable, Identifiable {
    /// A heading of the release notes ("Added") with its list.
    public struct Section: Equatable, Sendable {
        public let title: String
        public var changes: [String]
    }

    public let version: String
    /// GitHub's ID of the release's .ipa, which tells atvloadly exactly what to install.
    public let buildID: String
    /// What the release is mainly about, if its notes open with that.
    public let summary: String?
    public let sections: [Section]
    public var id: String { version }

    public init(version: String, buildID: String, summary: String? = nil, sections: [Section]) {
        self.version = version
        self.buildID = buildID
        self.summary = summary
        self.sections = sections
    }

    /// Reads GitHub's "latest release" response. Nil when that release isn't newer, or has no
    /// .ipa yet (the release workflow attaches it some minutes after publishing).
    public init?(gitHubRelease data: Data, installedVersion: String) throws {
        let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
        guard let update = Self.newest(of: [release], installedVersion: installedVersion) else { return nil }
        self = update
    }

    /// The newest of GitHub's list of releases, betas included, if it is newer.
    public static func newest(inGitHubReleases data: Data, installedVersion: String) throws -> AppUpdate? {
        newest(of: try JSONDecoder().decode([GitHubRelease].self, from: data), installedVersion: installedVersion)
    }

    public static func fetch(
        installedVersion: String, channel: UpdateChannel, session: URLSession = .shared
    ) async throws -> AppUpdate? {
        let address = channel == .beta ? ProjectLinks.releases : ProjectLinks.latestRelease
        guard let url = URL(string: address) else { return nil }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let (data, response) = try await session.data(for: request)
        // GitHub's rate limit and outages answer with an error page, not releases.
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return switch channel {
        case .stable: try AppUpdate(gitHubRelease: data, installedVersion: installedVersion)
        case .beta: try newest(inGitHubReleases: data, installedVersion: installedVersion)
        }
    }

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable {
            let id: Int
            let name: String
        }
        let tag: String
        let body: String?
        let assets: [Asset]
        let draft: Bool?
        var ipa: Asset? { assets.first { $0.name.hasSuffix(".ipa") } }

        enum CodingKeys: String, CodingKey {
            case tag = "tag_name"
            case body, assets, draft
        }
    }

    /// An installed version that can't be read is older than any release.
    private static func newest(of releases: [GitHubRelease], installedVersion: String) -> AppUpdate? {
        let installed = ReleaseVersion(installedVersion)
        let updates = releases.compactMap { release -> (version: ReleaseVersion, release: GitHubRelease)? in
            guard release.draft != true, release.ipa != nil,
                let version = ReleaseVersion(release.tag), installed.map({ version > $0 }) ?? true
            else { return nil }
            return (version, release)
        }
        guard let newest = updates.max(by: { $0.version < $1.version }), let ipa = newest.release.ipa else {
            return nil
        }
        let notes = newest.release.body ?? ""
        return AppUpdate(
            version: newest.version.description, buildID: String(ipa.id), summary: summary(ofNotes: notes),
            sections: sections(ofNotes: notes))
    }

    /// The paragraph before the first heading or list, without Markdown syntax.
    static func summary(ofNotes notes: String) -> String? {
        let lines = notes.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .drop(while: \.isEmpty)
            .prefix { line in !line.isEmpty && !["#", "- ", "* "].contains(where: line.hasPrefix) }
        return lines.isEmpty ? nil : plainText(lines.joined(separator: " "))
    }

    /// The `###` headings and `-` lists of the release notes, without Markdown syntax.
    static func sections(ofNotes notes: String) -> [Section] {
        var sections: [Section] = []
        for line in notes.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("#") {
                sections.append(Section(title: text.trimmingCharacters(in: ["#", " "]), changes: []))
            } else if text.hasPrefix("- ") || text.hasPrefix("* ") {
                if sections.isEmpty { sections.append(Section(title: "", changes: [])) }
                sections[sections.count - 1].changes.append(String(text.dropFirst(2)))
            } else if line.first?.isWhitespace == true, let last = sections.last?.changes.indices.last {
                // A wrapped list item.
                sections[sections.count - 1].changes[last] += " " + text
            }
        }
        return sections.filter { !$0.changes.isEmpty }.map { section in
            Section(title: section.title, changes: section.changes.map(plainText))
        }
    }

    /// The change without Markdown, and without the closing "(#8, closes #21)" that links it to its
    /// pull request, commits and issues, which only matters on GitHub.
    private static func plainText(_ markdown: String) -> String {
        guard let text = try? AttributedString(markdown: markdown) else { return markdown }
        let plain = String(text.characters)
        let references = ["pull", "commit", "issues"].map { "\(ProjectLinks.page)/\($0)/" }
        guard plain.hasSuffix(")"),
            let reference = text.runs.first(where: { run in
                references.contains { run.link?.absoluteString.hasPrefix($0) == true }
            })
        else { return plain }
        let before = String(text[..<reference.range.lowerBound].characters)
        guard let open = before.lastIndex(of: "(") else { return plain }
        return before[..<open].trimmingCharacters(in: .whitespaces)
    }
}
