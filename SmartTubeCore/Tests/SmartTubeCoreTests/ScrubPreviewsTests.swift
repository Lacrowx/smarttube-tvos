import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Scrub previews")
struct ScrubPreviewsTests {
    private let multivariant = """
        #EXTM3U
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-STREAM-INF:BANDWIDTH=2300000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1920x1080,FRAME-RATE=25
        https://manifest.googlevideo.com/a/1080/index.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=168130,CODECS="avc1.4D400C,mp4a.40.5",RESOLUTION=256x144,FRAME-RATE=25
        https://manifest.googlevideo.com/a/144/index.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=300694,CODECS="avc1.4D4015,mp4a.40.5",RESOLUTION=426x240,FRAME-RATE=25
        https://manifest.googlevideo.com/a/240/index.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=190888,CODECS="vp09.00.20.08,mp4a.40.5",RESOLUTION=426x240,FRAME-RATE=25
        https://manifest.googlevideo.com/a/vp9/index.m3u8
        """

    @Test("The small H.264 variant becomes the preview track")
    func previewTrack() {
        let lines = ScrubPreviews.added(toMultivariant: multivariant, scheme: "ytwebhls").components(separatedBy: "\n")
        #expect(lines[0] == "#EXTM3U")
        #expect(
            lines[1]
                == #"#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=300694,CODECS="avc1.4D4015",RESOLUTION=426x240,URI="ytwebhls://manifest.googlevideo.com/a/240/index.m3u8?scrub-previews""#
        )
        #expect(lines.dropFirst(2).joined(separator: "\n") == multivariant.dropFirst("#EXTM3U\n".count))
    }

    @Test("Nothing added to media playlists, live streams, or when no variant fits")
    func untouched() {
        let media = "#EXTM3U\n#EXTINF:5.2,\nhttps://a.googlevideo.com/seg.ts\n#EXT-X-ENDLIST"
        #expect(ScrubPreviews.added(toMultivariant: media, scheme: "x") == media)
        let live = multivariant.replacingOccurrences(of: "/a/", with: "/source/yt_live_broadcast/")
        #expect(ScrubPreviews.added(toMultivariant: live, scheme: "x") == live)
        let vp9 = multivariant.replacingOccurrences(of: "avc1", with: "vp09")
        #expect(ScrubPreviews.added(toMultivariant: vp9, scheme: "x") == vp9)
    }

    @Test("A preview playlist URL leads back to the variant's own")
    func url() throws {
        let preview = try #require(URL(string: "https://manifest.googlevideo.com/a/index.m3u8?scrub-previews"))
        #expect(ScrubPreviews.variant(of: preview)?.absoluteString == "https://manifest.googlevideo.com/a/index.m3u8")
        let variant = try #require(URL(string: "https://manifest.googlevideo.com/a/index.m3u8"))
        #expect(ScrubPreviews.variant(of: variant) == nil)
    }

    @Test("The variant's playlist is marked as keyframes only, its segments go through the app")
    func media() {
        let media = "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:7\n#EXTINF:5.2,\nhttps://a/seg.ts\n#EXT-X-ENDLIST"
        #expect(
            ScrubPreviews.keyframePlaylist(fromMedia: media, scheme: "ytwebhls")
                == "#EXTM3U\n#EXT-X-VERSION:4\n#EXT-X-I-FRAMES-ONLY\n#EXT-X-TARGETDURATION:7\n#EXTINF:5.2,\nytwebhls://a/seg.ts?scrub-preview-segment\n#EXT-X-ENDLIST"
        )
        let version7 = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:7"
        #expect(
            ScrubPreviews.keyframePlaylist(fromMedia: version7, scheme: "ytwebhls")
                == "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-I-FRAMES-ONLY\n#EXT-X-TARGETDURATION:7")
    }

    @Test("A preview segment URL leads back to the segment's own")
    func segmentURL() throws {
        let preview = try #require(URL(string: "https://a.googlevideo.com/id/1/file/seg.ts?scrub-preview-segment"))
        #expect(ScrubPreviews.segment(of: preview)?.absoluteString == "https://a.googlevideo.com/id/1/file/seg.ts")
        let playlist = try #require(URL(string: "https://manifest.googlevideo.com/a/index.m3u8?scrub-previews"))
        #expect(ScrubPreviews.segment(of: playlist) == nil)
    }

    @Test("The fragments of an MP4 file become a keyframe playlist, each range within its URL")
    func fragments() throws {
        let url = try #require(URL(string: "https://a.googlevideo.com/videoplayback?itag=133"))
        let index = DASHSegmentIndex(
            initLength: 700,
            segments: [.init(offset: 900, length: 100, duration: 5), .init(offset: 1000, length: 50, duration: 2.5)])
        let playlist = ScrubPreviews.keyframePlaylist(url: url, index: index, scheme: "ytlocalhls")
        #expect(
            playlist == """
                #EXTM3U
                #EXT-X-VERSION:7
                #EXT-X-TARGETDURATION:5
                #EXT-X-PLAYLIST-TYPE:VOD
                #EXT-X-I-FRAMES-ONLY
                #EXT-X-MAP:URI="https://a.googlevideo.com/videoplayback?itag=133",BYTERANGE="700@0"
                #EXTINF:5.00000,
                ytlocalhls://a.googlevideo.com/videoplayback?itag=133&range=900-999&scrub-preview-segment
                #EXTINF:2.50000,
                ytlocalhls://a.googlevideo.com/videoplayback?itag=133&range=1000-1049&scrub-preview-segment
                #EXT-X-ENDLIST

                """)
        let segment = try #require(
            URL(string: "ytlocalhls://a.googlevideo.com/videoplayback?itag=133&range=900-999&scrub-preview-segment"))
        #expect(
            ScrubPreviews.segment(of: segment)?.absoluteString
                == "ytlocalhls://a.googlevideo.com/videoplayback?itag=133&range=900-999")
    }

    @Test("Previews come from the best H.264 file up to 240p")
    func source() {
        func format(_ height: Int, _ codecs: String, url: String? = "https://a/v") -> VideoFormat {
            VideoFormat(
                label: "\(height)p", width: 0, height: height, fps: 30, mimeType: "video/mp4; codecs=\"\(codecs)\"",
                url: url.flatMap(URL.init(string:)))
        }
        let formats = [
            format(144, "avc1.4D400C"), format(240, "avc1.4D4015"), format(240, "av01.0.00M.08"),
            format(360, "avc1.42001E, mp4a.40.2"), format(720, "avc1.4D401F"),
        ]
        #expect(ScrubPreviews.source(among: formats) == formats[1])
        let withoutAddress = [format(240, "avc1.4D4015", url: nil), formats[2]]
        #expect(ScrubPreviews.source(among: withoutAddress) == nil)
        #expect(ScrubPreviews.source(among: withoutAddress, needsAddress: false) == withoutAddress[0])
    }
}
