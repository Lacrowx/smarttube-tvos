import Foundation

/// The error the HLS proxy hands to AVPlayer for an upstream HTTP status, or `nil` when the
/// response should be served. A 403 becomes the URL error `qualityRecoveryAction` maps to the
/// 403 recovery; any other status of 400 or above becomes a bad server response.
public func hlsProxyUpstreamError(statusCode: Int) -> NSError? {
    guard statusCode >= 400 else { return nil }
    let code = statusCode == 403 ? NSURLErrorNoPermissionsToReadFile : NSURLErrorBadServerResponse
    return NSError(
        domain: NSURLErrorDomain, code: code,
        userInfo: [NSLocalizedDescriptionKey: "HLS upstream returned HTTP \(statusCode)"])
}
