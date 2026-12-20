import Foundation

/// The scrambled `n` query parameter of YouTube's adaptive stream URLs. The CDN refuses the
/// files until it is replaced with the solved value.
public enum HLSNChallenge {

    /// The `n` query value of an adaptive (non-HLS) stream URL.
    public static func queryValue(in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "n" }?.value
    }

    /// `url` with its `n` query value replaced by its entry in `solutions`, or `url` unchanged.
    /// The rest stays as it was encoded: decoding and encoding the query again turns the `%2B`
    /// of a signature into a `+`, which the CDN reads as a space.
    public static func solvingQueryValue(in url: URL, with solutions: [String: String]) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let unsolved = queryValue(in: url),
            let solved = solutions[unsolved]?.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        else { return url }
        components.percentEncodedQueryItems = components.percentEncodedQueryItems?.map {
            $0.name == "n" ? URLQueryItem(name: "n", value: solved) : $0
        }
        return components.url ?? url
    }
}

extension PlayerInfo {

    /// The distinct `n` challenges in the formats' adaptive URLs.
    public var nChallenges: [String] {
        Array(Set(formats.compactMap { $0.url.flatMap(HLSNChallenge.queryValue(in:)) }))
    }

    /// A copy whose format URLs carry the solved `n` values.
    public func solvingNChallenges(_ solutions: [String: String]) -> PlayerInfo {
        let solvedFormats = formats.map { format in
            var format = format
            format.url = format.url.map { HLSNChallenge.solvingQueryValue(in: $0, with: solutions) }
            return format
        }
        return PlayerInfo(
            video: video, formats: solvedFormats, hlsURL: hlsURL, dashURL: dashURL, captionTracks: captionTracks,
            trackingURLs: trackingURLs, endCards: endCards)
    }
}
