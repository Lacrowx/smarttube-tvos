import Foundation

/// The project's public pages.
package enum ProjectLinks {
    package static let repository = "Lacrowx/smarttube-tvos"
    package static let page = "https://github.com/\(repository)"
    package static let updateGuide = "\(page)#updates"
    package static let latestRelease = "https://api.github.com/repos/\(repository)/releases/latest"
}

/// A release that is newer than the running app.
package struct AppUpdate: Equatable, Sendable, Identifiable {
    /// A heading of the release notes ("Added") with its list.
    package struct Section: Equatable, Sendable {
        package let title: String
        package var changes: [String]
    }

    package let version: String
    package let sections: [Section]
    package var id: String { version }

    package init(version: String, sections: [Section]) {
        self.version = version
        self.sections = sections
    }

    /// Reads GitHub's "latest release" response. Nil when that release isn't newer, or has no
    /// .ipa yet (the release workflow attaches it some minutes after publishing).
    package init?(gitHubRelease data: Data, installedVersion: String) throws {
        struct Release: Decodable {
            struct Asset: Decodable { let name: String }
            let tag: String
            let body: String?
            let assets: [Asset]

            enum CodingKeys: String, CodingKey {
                case tag = "tag_name"
                case body, assets
            }
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        let version = release.tag.hasPrefix("v") ? String(release.tag.dropFirst()) : release.tag
        guard release.assets.contains(where: { $0.name.hasSuffix(".ipa") }),
            Self.isVersion(version, newerThan: installedVersion)
        else { return nil }
        self.init(version: version, sections: Self.sections(ofNotes: release.body ?? ""))
    }

    /// Asks GitHub for the latest release.
    package static func fetch(installedVersion: String, session: URLSession = .shared) async throws -> AppUpdate? {
        guard let url = URL(string: ProjectLinks.latestRelease) else { return nil }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let (data, _) = try await session.data(for: request)
        return try AppUpdate(gitHubRelease: data, installedVersion: installedVersion)
    }

    static func isVersion(_ version: String, newerThan other: String) -> Bool {
        func numbers(_ text: String) -> [Int] {
            var parts = text.split(separator: ".").map { Int($0) ?? 0 }
            while parts.last == 0 { parts.removeLast() }  // 5.8.0 is 5.8
            return parts
        }
        return numbers(other).lexicographicallyPrecedes(numbers(version))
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

    private static func plainText(_ markdown: String) -> String {
        guard let text = try? AttributedString(markdown: markdown) else { return markdown }
        return String(text.characters)
    }
}
