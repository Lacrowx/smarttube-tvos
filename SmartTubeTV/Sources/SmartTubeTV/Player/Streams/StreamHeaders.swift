import AVFoundation

/// The headers a stream server gets, from AVPlayer's own requests (`assetOptions`) and the app's.
struct StreamHeaders: Equatable {
    let userAgent: String
    /// Also names youtube.com as the page the request comes from, as a browser does: the HLS
    /// servers answer with the higher qualities only then.
    var fromYouTubePage = false

    var fields: [String: String] {
        var fields = ["User-Agent": userAgent]
        if fromYouTubePage {
            fields["Origin"] = "https://www.youtube.com"
            fields["Referer"] = "https://www.youtube.com/"
        }
        return fields
    }

    /// Options that make an `AVURLAsset` send these headers.
    var assetOptions: [String: Any] { ["AVURLAssetHTTPHeaderFieldsKey": fields] }
}

extension URLRequest {
    mutating func setHeaders(_ headers: StreamHeaders) {
        for (name, value) in headers.fields { setValue(value, forHTTPHeaderField: name) }
    }
}
