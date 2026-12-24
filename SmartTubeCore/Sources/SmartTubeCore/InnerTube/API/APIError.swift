import Foundation

public enum APIError: LocalizedError {
    case httpError(Int)
    case decodingError(String)
    case notAuthenticated
    case unavailable(String)
    case invalidURL(String)
    /// Thrown when YouTube's `/player` response indicates the request was blocked due to
    /// the source IP address (VPN, proxy, shared datacenter IP). The associated value is
    /// the raw `playabilityStatus.reason` string from the response.
    case ipBlocked(String)
    /// Thrown when the video is age-restricted or otherwise requires the user to sign in
    /// before it can be played. Unlike `unavailable`, retrying with the same credentials
    /// will not succeed — the user must authenticate first.
    case signInRequired

    public var errorDescription: String? {
        switch self {
        case .httpError(let code): return String(localized: "HTTP error \(code)")
        case .decodingError(let msg): return String(localized: "Decoding error: \(msg)")
        case .notAuthenticated: return String(localized: "You are not signed in")
        case .unavailable(let reason): return reason
        case .invalidURL(let endpoint): return String(localized: "Could not build URL for endpoint: \(endpoint)")
        case .ipBlocked:
            return
                String(
                    localized:
                        "YouTube is temporarily blocking this network. Disable your VPN, try a different VPN server, or wait a few minutes and retry."
                )
        case .signInRequired:
            return String(localized: "This video is age-restricted or requires sign in to watch.")
        }
    }

    /// YouTube answered "OK" but none of the formats has a URL this client can play.
    static let missingStreamURLs = APIError.unavailable(missingStreamURLsReason)
    private static let missingStreamURLsReason = String(
        localized: "YouTube sent no playable stream for this video. Try again.")

    public var isMissingStreamURLs: Bool {
        if case .unavailable(Self.missingStreamURLsReason) = self { true } else { false }
    }
}
