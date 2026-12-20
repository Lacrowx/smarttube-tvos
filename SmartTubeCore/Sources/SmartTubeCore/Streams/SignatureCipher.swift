import Foundation

/// A stream URL YouTube sent scrambled: a format's `signatureCipher` (or `cipher`) field, a
/// query string with the URL, the scrambled signature `s`, and the query parameter `sp` the
/// solved signature goes in. The player script's signature function solves `s`.
public struct SignatureCipher: Hashable, Sendable {
    public let url: URL
    public let signature: String
    public let parameter: String

    public init(url: URL, signature: String, parameter: String) {
        self.url = url
        self.signature = signature
        self.parameter = parameter
    }

    /// Parses `url=…&s=…&sp=…` (form-encoded). Nil without a URL or a signature.
    public init?(queryString: String) {
        // Not `percentEncodedQuery`: its setter traps on a stray `%` in the server's text.
        let items =
            URLComponents(string: "?" + queryString.replacingOccurrences(of: "+", with: "%20"))?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard let urlString = value("url"), let url = URL(string: urlString), let signature = value("s"),
            !signature.isEmpty
        else { return nil }
        self.init(url: url, signature: signature, parameter: value("sp") ?? "signature")
    }

    /// A `/player` format's `signatureCipher` (or older `cipher`) field.
    init?(format: [String: Any]) {
        guard let raw = (format["signatureCipher"] ?? format["cipher"]) as? String else { return nil }
        self.init(queryString: raw)
    }

    /// The playable URL with `solved` in the signature parameter.
    public func url(solving solved: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=/?")
        guard let encoded = solved.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        let separator = url.query == nil ? "?" : "&"
        return URL(string: url.absoluteString + separator + parameter + "=" + encoded)
    }
}

extension VideoFormat {
    /// Identifies a format among the repeats YouTube sends for multi-language uploads: its
    /// URL (scrambled or not), else its type, label and bitrate.
    var deduplicationKey: String {
        (url ?? signatureCipher?.url)?.absoluteString ?? "\(mimeType)-\(label)-\(bitrate ?? 0)"
    }
}

extension PlayerInfo {

    /// The distinct scrambled signatures of the formats YouTube sent scrambled.
    public var signatureChallenges: [String] {
        Array(Set(formats.compactMap { $0.signatureCipher?.signature }))
    }

    /// A copy without the formats at `urls` (files the CDN refuses).
    public func droppingFormats(at urls: Set<URL>) -> PlayerInfo {
        PlayerInfo(
            video: video, formats: formats.filter { $0.url.map { !urls.contains($0) } ?? true }, hlsURL: hlsURL,
            dashURL: dashURL, captionTracks: captionTracks, trackingURLs: trackingURLs, endCards: endCards)
    }

    /// A copy whose scrambled formats carry their solved URLs; those without a solution stay
    /// without a URL.
    public func solvingSignatures(_ solutions: [String: String]) -> PlayerInfo {
        let solvedFormats = formats.map { format in
            guard let cipher = format.signatureCipher, let solved = solutions[cipher.signature] else { return format }
            var format = format
            format.url = cipher.url(solving: solved)
            format.signatureCipher = nil
            return format
        }
        return PlayerInfo(
            video: video, formats: solvedFormats, hlsURL: hlsURL, dashURL: dashURL, captionTracks: captionTracks,
            trackingURLs: trackingURLs, endCards: endCards)
    }
}
