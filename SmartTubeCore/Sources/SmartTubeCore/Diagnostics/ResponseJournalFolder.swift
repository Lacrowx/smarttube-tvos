import Foundation
import os

private let journalLog = Logger(subsystem: appSubsystem, category: "ResponseJournal")

/// The journal on disk: `entries.json` and one compressed file per kept body. The oldest bodies
/// go once all of them together exceed `sizeLimit` bytes.
actor ResponseJournalFolder {
    typealias Contents = (entries: [ResponseJournal.Entry], bodies: [(entry: ResponseJournal.Entry, body: Data)])

    private let url: URL
    private let sizeLimit: Int
    nonisolated private var entriesFile: URL { url.appending(path: "entries.json") }

    init(url: URL, sizeLimit: Int) {
        self.url = url
        self.sizeLimit = sizeLimit
    }

    /// The entries an earlier run left.
    nonisolated func readEntries() -> [ResponseJournal.Entry]? {
        guard let data = try? Data(contentsOf: entriesFile) else { return nil }
        return try? Self.decoder.decode([ResponseJournal.Entry].self, from: data)
    }

    func write(_ take: @Sendable () -> Contents) {
        let (entries, bodies) = take()
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Self.encoder.encode(entries).write(to: entriesFile, options: .atomic)
            for (entry, body) in bodies {
                let compressed = try (ResponseRedactor.redact(body) as NSData).compressed(using: .zlib)
                try compressed.write(to: url.appending(path: Self.fileName(of: entry)), options: .atomic)
            }
            if !bodies.isEmpty { try removeOldest() }
        } catch {
            journalLog.error("not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Six digits, so the files sort by age.
    static func fileName(of entry: ResponseJournal.Entry) -> String {
        let endpoint = entry.endpoint.replacingOccurrences(of: "/", with: "_")
        return String(format: "%06d", entry.id) + "-\(endpoint)-\(entry.client).json.z"
    }

    private func removeOldest() throws {
        let files = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey])
            .filter { $0.pathExtension == "z" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        var total = 0
        for file in files {
            total += try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            if total > sizeLimit { try FileManager.default.removeItem(at: file) }
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
