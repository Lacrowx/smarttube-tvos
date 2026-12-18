import Foundation

extension InnerTubeAPI {
    // MARK: – Shorts reelItemRenderer parser
    nonisolated func parseReelItemRenderer(_ r: [String: Any]) -> Video? {
        guard let videoId = r["videoId"] as? String else { return nil }
        let title = (r["headline"] as? [String: Any]).flatMap { extractText($0) } ?? ""
        let thumbnails = (r["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let thumbURL = thumbnails?.last.flatMap { $0["url"] as? String }.flatMap { URL(string: $0) }

        // channelTitle: ownerText or shortBylineText — for collab videos YouTube
        // renders multiple runs ("Inequality Media and Robert Reich"). Take only the
        // first run that has a navigationEndpoint (the primary/uploading channel) so
        // video cards show the uploader name rather than the full collab string (#118).
        let channelTitle: String = {
            let ownerDict = (r["ownerText"] as? [String: Any]) ?? (r["shortBylineText"] as? [String: Any])
            if let runs = ownerDict?["runs"] as? [[String: Any]],
                let first = runs.first(where: { $0["navigationEndpoint"] != nil }),
                let text = first["text"] as? String
            {
                return text
            }
            return ownerDict.flatMap { extractText($0) } ?? ""
        }()

        // channelId: navigationEndpoint.reelWatchEndpoint.channelId (primary)
        // or ownerText/shortBylineText runs[0].navigationEndpoint.browseEndpoint.browseId (fallback)
        let channelId: String? = {
            if let channelId = (r["navigationEndpoint"] as? [String: Any])
                .flatMap({ ($0["reelWatchEndpoint"] as? [String: Any])?["channelId"] as? String })
            {
                return channelId
            }
            let sourceKey = r["ownerText"] != nil ? "ownerText" : "shortBylineText"
            guard let runs = (r[sourceKey] as? [String: Any])?["runs"] as? [[String: Any]],
                let first = runs.first,
                let nav = first["navigationEndpoint"] as? [String: Any],
                let browse = nav["browseEndpoint"] as? [String: Any]
            else { return nil }
            return browse["browseId"] as? String
        }()

        return Video(
            id: videoId, title: title, channelTitle: channelTitle, channelId: channelId,
            thumbnailURL: thumbURL, duration: nil,
            viewCount: {
                let vcText = (r["viewCountText"] as? [String: Any]).flatMap { extractText($0) }
                return vcText.flatMap { extractNumber($0) }
            }(),
            isLive: false, isShort: true, hasPortraitThumbnail: true, badges: []
        )
    }
}
