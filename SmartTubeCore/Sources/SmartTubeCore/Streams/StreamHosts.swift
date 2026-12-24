import Foundation
import Network
import os

/// The servers video streams come from. Every stream URL names two that have the file
/// (`mn=sn-aaaa,sn-bbbb`); this moves URLs off a server whose connection got stuck slow
/// (`ThroughputDropDetector`), or that failed a SABR stream. AVPlayer keeps one connection per
/// server, so another server is the only way to a new one.
public final class StreamHosts: Sendable {
    public static let shared = StreamHosts()

    /// How long a slow host is avoided.
    static let avoidFor: TimeInterval = 30 * 60

    private let slow = OSAllocatedUnfairLock<[String: Date]>(initialState: [:])

    public init() {}

    public func markSlow(_ host: String, now: Date = Date()) {
        slow.withLock { $0[host] = now }
    }

    /// `url`, or its mirror when its own host is slow and the mirror's isn't.
    public func reroute(_ url: URL, now: Date = Date()) -> URL {
        guard let host = url.host(), isSlow(host, now: now), let mirror = Self.mirror(of: url),
            let mirrorHost = mirror.host(), !isSlow(mirrorHost, now: now)
        else { return url }
        return mirror
    }

    /// An HLS media playlist with its segments rerouted. They all come from one host.
    public func reroute(playlist: String) -> String {
        guard !slow.withLock({ $0.isEmpty }),
            let line = playlist.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("https://") }),
            let url = URL(string: String(line)), let host = url.host(),
            let newHost = reroute(url).host(), newHost != host
        else { return playlist }
        return playlist.replacingOccurrences(of: "https://\(host)/", with: "https://\(newHost)/")
    }

    private func isSlow(_ host: String, now: Date) -> Bool {
        slow.withLock { $0[host] }.map { now.timeIntervalSince($0) < Self.avoidFor } ?? false
    }

    /// The same file on the other server `url` names, or nil when it names only one. The first
    /// is `rr<mvi>---<mn 1>`, the second `rr<fvip>---<mn 2>`.
    public static func mirror(of url: URL) -> URL? {
        guard let host = url.host(), host.hasSuffix(".googlevideo.com"),
            let servers = parameter("mn", of: url)?.split(separator: ",").map(String.init), servers.count > 1,
            let first = parameter("mvi", of: url), let second = parameter("fvip", of: url)
        else { return nil }
        let hosts = ["rr\(first)---\(servers[0]).googlevideo.com", "rr\(second)---\(servers[1]).googlevideo.com"]
        guard let other = hosts.last(where: { $0 != host }) else { return nil }
        return URL(string: url.absoluteString.replacingOccurrences(of: "https://\(host)/", with: "https://\(other)/"))
    }

    /// Whether YouTube gave `url` to an IPv4 address. Its servers may refuse it to any other (403),
    /// also to the IPv6 address of the same device.
    public static func isIssuedToIPv4(_ url: URL) -> Bool {
        parameter("ip", of: url).flatMap { IPv4Address($0) } != nil
    }

    public static func isIssuedToIPv6(_ url: URL) -> Bool {
        parameter("ip", of: url).flatMap { IPv6Address($0) } != nil
    }

    /// Until when YouTube serves `url`.
    static func expiry(of url: URL) -> Date? {
        parameter("expire", of: url).flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:))
    }

    /// A stream URL's parameter, from its query or, in HLS URLs, its path (`/mn/a,b/mvi/4/`).
    private static func parameter(_ name: String, of url: URL) -> String? {
        if let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
            let value = items.first(where: { $0.name == name })?.value
        {
            return value
        }
        let path = url.pathComponents
        guard let index = path.firstIndex(of: name), index + 1 < path.count else { return nil }
        return path[index + 1]
    }
}
