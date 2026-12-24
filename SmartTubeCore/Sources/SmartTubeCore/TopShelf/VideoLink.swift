import Foundation

/// The app's own link to a video, `smarttube://video/<id>`: what picking one in the Top Shelf opens.
/// The app's Info.plist registers the scheme.
public enum VideoLink {
    public static func url(videoID: String) -> URL? {
        URL(string: "smarttube://video/\(videoID)")
    }

    /// The video `url` links to; nil when it isn't such a link. Any app can open one.
    public static func videoID(in url: URL) -> String? {
        url.absoluteString.wholeMatch(of: /smarttube:\/\/video\/([A-Za-z0-9_-]{11})/).map { String($0.1) }
    }
}
