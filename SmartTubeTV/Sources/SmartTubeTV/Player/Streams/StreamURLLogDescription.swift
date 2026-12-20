import Foundation

extension URL {
    /// A stream URL as the device log may show it: host, file name, itag and signing client.
    /// Signed stream URLs carry the viewer's IP address and a signature, and `AppLogger` logs
    /// every message as public, so the full URL never goes into a log line.
    var logDescription: String {
        var text = host() ?? scheme ?? "?"
        let file = lastPathComponent
        if !file.isEmpty, file != "/" { text += "/" + file }
        if let itag = streamParameter("itag") { text += " itag=\(itag)" }
        if let client = streamParameter("c") { text += " c=\(client)" }
        return text
    }

    /// A googlevideo parameter, from the query (`?itag=22`) or the path (`/itag/22/`).
    private func streamParameter(_ name: String) -> String? {
        if let value = URLComponents(url: self, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == name })?.value
        {
            return value
        }
        let parts = pathComponents
        guard let index = parts.firstIndex(of: name), index + 1 < parts.count else { return nil }
        return parts[index + 1]
    }
}

extension Error {
    /// A player item's error for the device log: domain, code and message, plus the underlying
    /// error's domain and code. The full description is left out: its user info holds the
    /// failing stream URL.
    var logDescription: String {
        let error = self as NSError
        var text = "\(error.domain) \(error.code): \(error.localizedDescription)"
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            text += " (underlying \(underlying.domain) \(underlying.code))"
        }
        return text
    }
}
