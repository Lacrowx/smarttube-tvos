import Foundation
import os

private let oEmbedLog = Logger(subsystem: appSubsystem, category: "OEmbed")

/// YouTube's oEmbed endpoint, which tells a video's original title and its channel without an account.
final class OEmbed: Sendable {
    static let shared = OEmbed { request in
        guard let (data, response) = try? await URLSession.shared.data(for: request),
            let status = (response as? HTTPURLResponse)?.statusCode
        else { return nil }
        return (status, data)
    }

    /// Asking on after "too many requests" could make YouTube refuse for longer.
    static let pause: TimeInterval = 3600

    private let pausedUntil = OSAllocatedUnfairLock(initialState: Date.distantPast)
    private let fetch: @Sendable (URLRequest) async -> (status: Int, data: Data)?

    init(fetch: @escaping @Sendable (URLRequest) async -> (status: Int, data: Data)?) {
        self.fetch = fetch
    }

    /// nil when YouTube doesn't answer, as for videos that can't be embedded, and during a pause.
    func answer(videoId: String, timeout: TimeInterval, now: Date = Date()) async -> Data? {
        guard now >= pausedUntil.withLock({ $0 }) else { return nil }
        var components = URLComponents(string: "https://www.youtube.com/oembed")
        components?.queryItems = [
            URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=\(videoId)"),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpShouldHandleCookies = false
        guard let (status, data) = await fetch(request) else { return nil }
        if status == 429 {
            oEmbedLog.error("too many requests: paused for an hour")
            pausedUntil.withLock { $0 = now + Self.pause }
        }
        return status == 200 ? data : nil
    }
}
