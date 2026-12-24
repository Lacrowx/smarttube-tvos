import Foundation

extension SABRStream {
    /// Asks for one piece of `format`; `SABRAnswer` reads what comes back.
    /// - Parameter grant: the stream's by default.
    public func request(for piece: Piece, of format: Format, with grant: Grant? = nil) -> URLRequest {
        let grant = grant ?? self.grant
        var request = URLRequest(url: grant.url)
        request.httpMethod = "POST"
        request.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
        request.setValue("application/vnd.yt-ump", forHTTPHeaderField: "Accept")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = body(for: piece, of: format, with: grant)
        return request
    }

    func body(for piece: Piece, of format: Format, with grant: Grant? = nil) -> Data {
        // There is no way to ask for video alone, so the audio is reported as buffered.
        let companion = format.isAudio ? nil : formats.first(where: \.isAudio)
        var buffered = companion.map { [BufferedRange.everything(of: $0.id)] } ?? []
        var body = Data()
        func append(playerStateAtMs time: Int) {
            body.appendLenField(fieldNumber: 1, value: playerState(atMs: time, playing: format))
            for id in [format.id, companion?.id].compactMap(\.self) {
                body.appendLenField(fieldNumber: 2, value: id.encoded)
            }
        }
        switch piece {
        case .header, .liveHead:
            body.appendLenField(fieldNumber: 1, value: playerState(atMs: 0, playing: format))
            buffered.append(.everything(of: format.id))
        case .segment(let segment):
            // The middle: rounded times at the edges could name the neighbour.
            let time = segment.startMs + segment.durationMs / 2
            append(playerStateAtMs: time)
            buffered += BufferedRange.everything(of: format.id, except: segment)
        case .moment(let ms):
            append(playerStateAtMs: ms)
        }
        for range in buffered { body.appendLenField(fieldNumber: 3, value: range.encoded) }
        body.appendLenField(fieldNumber: 5, value: grant?.configuration ?? configuration)
        for (field, id) in [(16, format.isAudio ? format.id : companion?.id), (17, format.isAudio ? nil : format.id)] {
            if let id { body.appendLenField(fieldNumber: field, value: id.encoded) }
        }
        var streamer = Data()
        streamer.appendLenField(fieldNumber: 1, value: clientInfo)
        body.appendLenField(fieldNumber: 19, value: streamer)
        return body
    }

    private func playerState(atMs time: Int, playing format: Format) -> Data {
        var state = Data()
        state.appendVarintField(fieldNumber: 28, value: time)
        state.appendVarintField(fieldNumber: 40, value: format.isAudio ? 1 : 0)
        if !format.isAudio { state.appendLenField(fieldNumber: 38, value: Self.decoders(for: format)) }
        return state
    }

    /// Every codec: the caller has chosen a file it can play, and one this leaves out is refused. HDR only for
    /// an HDR file: a player that can show HDR is refused the SDR file of the same video.
    private static func decoders(for format: Format) -> Data {
        var decoders = Data()
        for codec in [h264, vp9, av1] {
            var decoder = Data()
            decoder.appendVarintField(fieldNumber: 1, value: codec)
            decoder.appendVarintField(fieldNumber: 2, value: 1)
            decoder.appendVarintField(fieldNumber: 15, value: 1)
            decoders.appendLenField(fieldNumber: 1, value: decoder)
        }
        decoders.appendVarintField(fieldNumber: 5, value: format.isHDR ? hdr10AndHLG : 0)
        return decoders
    }
    private static let (h264, vp9, av1) = (2, 4, 8)
    private static let hdr10AndHLG = 3

    private var clientInfo: Data {
        var info = Data()
        func append(_ key: String, as field: Int) {
            if let text = client.text(key) { info.appendLenField(fieldNumber: field, value: Data(text.utf8)) }
        }
        append("deviceMake", as: 12)
        append("deviceModel", as: 13)
        info.appendVarintField(fieldNumber: 16, value: client.nameID)
        append("clientVersion", as: 17)
        append("osName", as: 18)
        append("osVersion", as: 19)
        return info
    }
}

extension SABRStream.FormatID {
    var encoded: Data {
        var data = Data()
        data.appendVarintField(fieldNumber: 1, value: itag)
        if let lastModified { data.appendVarintField(fieldNumber: 2, value: lastModified) }
        if let tags { data.appendLenField(fieldNumber: 3, value: Data(tags.utf8)) }
        return data
    }
}

/// Segments of a file reported as already there.
private struct BufferedRange {
    let format: SABRStream.FormatID
    let segments: ClosedRange<Int>
    let startMs: Int
    let durationMs: Int

    private static let lastSegment = Int(Int32.max)
    /// Past the end of any video.
    private static let endMs = 1 << 52

    static func everything(of format: SABRStream.FormatID) -> Self {
        Self(format: format, segments: 1...lastSegment, startMs: 0, durationMs: endMs)
    }

    static func everything(of format: SABRStream.FormatID, except segment: SABRStream.Segment) -> [Self] {
        let next = segment.startMs + segment.durationMs
        let after = Self(
            format: format, segments: segment.number + 1...lastSegment, startMs: next, durationMs: endMs - next)
        guard segment.number > 1 else { return [after] }
        return [Self(format: format, segments: 1...segment.number - 1, startMs: 0, durationMs: segment.startMs), after]
    }

    var encoded: Data {
        var time = Data()
        time.appendVarintField(fieldNumber: 1, value: startMs)
        time.appendVarintField(fieldNumber: 2, value: durationMs)
        time.appendVarintField(fieldNumber: 3, value: 1000)
        var data = Data()
        data.appendLenField(fieldNumber: 1, value: format.encoded)
        data.appendVarintField(fieldNumber: 2, value: startMs)
        data.appendVarintField(fieldNumber: 3, value: durationMs)
        data.appendVarintField(fieldNumber: 4, value: segments.lowerBound)
        data.appendVarintField(fieldNumber: 5, value: segments.upperBound)
        data.appendLenField(fieldNumber: 6, value: time)
        return data
    }
}
