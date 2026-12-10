import Foundation
import os

/// The titles videos were uploaded with. The feeds are requested in English (the parsers read
/// English text), so YouTube fills them with machine-translated titles where a video has one;
/// its oEmbed endpoint always answers with the original.
public final class OriginalTitles: Sendable {
    public static let shared = OriginalTitles(
        file: URL.cachesDirectory.appending(path: "original-titles.json"), fetch: oEmbedTitle)

    /// Titles older than this are asked for again: a channel may have renamed the video.
    static let keepFor: TimeInterval = 7 * 24 * 3600

    private struct Entry: Codable {
        let title: String
        let loaded: Date
    }
    private struct State {
        var entries: [String: Entry]
        var isSaveScheduled = false
    }

    private let state: OSAllocatedUnfairLock<State>
    private let file: URL?
    private let fetch: @Sendable (String) async -> String?

    init(file: URL?, now: Date = Date(), fetch: @escaping @Sendable (String) async -> String?) {
        let saved =
            file.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        state = OSAllocatedUnfairLock(
            initialState: State(entries: saved.filter { now.timeIntervalSince($0.value.loaded) < Self.keepFor }))
        self.file = file
        self.fetch = fetch
    }

    /// The video's original title, when it is already known.
    public func cached(_ videoId: String) -> String? {
        state.withLock { $0.entries[videoId]?.title }
    }

    /// The video's original title, or nil when YouTube doesn't give one.
    public func load(_ videoId: String, now: Date = Date()) async -> String? {
        if let title = cached(videoId) { return title }
        // Playlist cards carry a playlist ID.
        guard videoId.count == 11, let title = await fetch(videoId) else { return nil }
        let schedulesSave = state.withLock { state in
            state.entries[videoId] = Entry(title: title, loaded: now)
            defer { state.isSaveScheduled = true }
            return !state.isSaveScheduled
        }
        if schedulesSave, file != nil {
            // One write for a screenful of cards.
            Task.detached(priority: .utility) { [self] in
                try? await Task.sleep(for: .seconds(3))
                save()
            }
        }
        return title
    }

    func save() {
        let entries = state.withLock { state in
            state.isSaveScheduled = false
            return state.entries
        }
        guard let file, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: file, options: .atomic)
    }

    @Sendable private static func oEmbedTitle(videoId: String) async -> String? {
        var components = URLComponents(string: "https://www.youtube.com/oembed")
        components?.queryItems = [
            URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=\(videoId)"),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpShouldHandleCookies = false
        guard let (data, response) = try? await URLSession.shared.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return title(fromOEmbed: data)
    }

    static func title(fromOEmbed data: Data) -> String? {
        struct Answer: Decodable { let title: String }
        return try? JSONDecoder().decode(Answer.self, from: data).title
    }
}
