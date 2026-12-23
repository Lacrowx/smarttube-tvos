import Foundation
import SmartTubeCore
import os

private let fileLog = Logger(subsystem: appSubsystem, category: "SABRFile")

/// A file of a `SABRStream`: its header, and its segments one at a time.
struct SABRFile: Sendable {
    let stream: SABRStream
    let format: SABRStream.Format
    let http: any MediaHTTP
    let overIPv4: Bool
    /// The file can be had elsewhere too, so a failure is passed on instead of waited out.
    var hasAlternative = false

    private static let maximumRetries = 3

    /// The file up to its first segment. Throws `attestationRequired` also when only the media after the first
    /// minute would need one.
    func header() async throws -> Data {
        var header = Data()
        let answer = try await deliver(.header) { header += $0 }
        guard !answer.asksForAttestation else { throw SABRAnswer.Refusal.attestationRequired }
        return header
    }

    /// Passes on the bytes of `piece` while they arrive, and returns the answer they came with. An answer without
    /// all of them is replaced: the next one goes on where that one ended.
    /// - Parameter length: how many bytes `piece` has to have, where that is known.
    @discardableResult
    func deliver(
        _ piece: SABRStream.Piece, length: Int? = nil, to receive: (Data) async throws -> Void
    ) async throws -> SABRAnswer {
        var passedOn = 0
        var retries = 0
        while true {
            let before = passedOn
            let failure: any Error
            do {
                var answer = SABRAnswer(to: piece, of: format)
                guard try await !pass(piece, of: length, through: &answer, from: &passedOn, to: receive) else {
                    return answer
                }
                failure = passedOn > before ? URLError(.networkConnectionLost) : answer.refusal
            } catch {
                failure = error
            }
            try Task.checkCancellation()
            retries = passedOn > before ? 0 : retries + 1
            guard retries <= Self.maximumRetries, let pause = pause(after: failure) else { throw failure }
            if case SABRAnswer.Refusal.movedTo(let address) = failure { stream.move(to: address) }
            try await Task.sleep(for: pause)
        }
    }

    /// Sends one request. Returns whether `piece` was complete.
    /// - Parameter passedOn: how many of its bytes `receive` has already got.
    private func pass(
        _ piece: SABRStream.Piece, of length: Int?, through answer: inout SABRAnswer, from passedOn: inout Int,
        to receive: (Data) async throws -> Void
    ) async throws -> Bool {
        var request = stream.request(for: piece, of: format)
        request.timeoutInterval =
            hasAlternative
            ? FreshURLRetry.requestTimeout(
                remaining: PlaybackTuning.alternativeDeadline, cap: PlaybackTuning.sabrRequestTimeout)
            : PlaybackTuning.sabrRequestTimeout
        let response = try await http.stream(request, overIPv4: overIPv4)
        guard response.head.statusCode == 200 else {
            throw StreamFile.HTTPRefusal(status: response.head.statusCode)
        }
        var arrived = 0
        var isComplete = false
        do {
            for try await data in response.body {
                for media in answer.media(in: data) {
                    switch media {
                    case .begins(let announced):
                        guard announced == length ?? announced else {
                            fileLog.error("a segment of \(announced) bytes, expected \(length ?? 0)")
                            throw URLError(.badServerResponse)
                        }
                        arrived = 0
                    case .bytes(let bytes):
                        let new = bytes.dropFirst(passedOn - arrived)
                        arrived += bytes.count
                        guard !new.isEmpty else { continue }
                        try await receive(new)
                        passedOn += new.count
                    case .ends: isComplete = true
                    }
                }
            }
        } catch  where isComplete && piece != .header {
            // Nothing of the segment is missing. A header's answer has to be whole: what follows says whether the
            // stream will ask for an attestation.
        }
        return isComplete
    }

    /// How long to wait before asking again after `failure`; nil when that is no use.
    private func pause(after failure: any Error) -> Duration? {
        switch failure {
        case SABRAnswer.Refusal.movedTo: return .zero
        case _ where hasAlternative: return nil
        // AVPlayer has given the segment up by then, and a header that doesn't come is left out.
        case URLError.timedOut: return nil
        case SABRAnswer.Refusal.retry(let milliseconds):
            let pause = Duration.milliseconds(milliseconds)
            return pause <= PlaybackTuning.sabrMaximumPause ? pause : nil
        default:
            let status = (failure as? StreamFile.HTTPRefusal)?.status
            return FreshURLRetry.isRetryable(status: status, error: failure) ? FreshURLRetry.interval : nil
        }
    }
}

struct SABRSegments: SegmentSource {
    let file: SABRFile
    let segments: [SABRStream.Segment]
    let lengths: [Int]

    func deliver(_ number: Int, to receive: (Data) async throws -> Void) async throws {
        try await file.deliver(.segment(segments[number]), length: lengths[number], to: receive)
    }
}

// MARK: - From the file's header

extension SABRFile {
    /// The track of an MP4 file; nil when its header can't be read.
    func mp4Track() async throws -> StreamTrack? {
        guard let codecs = DASHToHLS.codecs(fromMimeType: format.description.mimeType) else { return nil }
        return try await mp4Track(codecs: codecs)?.track
    }

    /// Nil when the header can't be read.
    func videoTrack() async throws -> VideoTrack? {
        let description = format.description
        guard let codecs = DASHToHLS.codecs(fromMimeType: description.mimeType) else { return nil }
        guard description.mimeType.hasPrefix("video/mp4") else {
            return try await webMTrack(hdr: codecs == "vp9.2")
        }
        guard let (track, index) = try await mp4Track(codecs: codecs) else { return nil }
        return VideoTrack(
            format: description, width: description.width, height: description.height,
            frameRate: DASHToHLS.frameRate(
                declared: max(description.fps, 1), segmentDurations: index.segments.map(\.duration)),
            track: track)
    }

    private func mp4Track(codecs: String) async throws -> (track: StreamTrack, index: DASHSegmentIndex)? {
        let header = try await header()
        guard let index = DASHSegmentIndex.parse(header) else { return nil }
        let initSegment = header.prefix(Int(index.initLength))
        return (
            StreamTrack(segments: segments(of: index), initSegment: initSegment, index: index, codecs: codecs), index
        )
    }

    func segments(of index: DASHSegmentIndex) -> SABRSegments {
        var start = 0.0
        let segments = index.segments.enumerated().map { position, segment in
            defer { start += segment.duration }
            return SABRStream.Segment(
                number: position + 1, startMs: Int((start * 1000).rounded()),
                durationMs: Int((segment.duration * 1000).rounded()))
        }
        return SABRSegments(file: self, segments: segments, lengths: index.segments.map { Int($0.length) })
    }

    private func webMTrack(hdr: Bool) async throws -> VideoTrack? {
        guard case .complete(let index) = WebMIndex.parse([UInt8](try await header()), isWholeHeader: true),
            let fileLength = format.length
        else { return nil }
        let segments = index.segments.enumerated().map { position, segment in
            SABRStream.Segment(
                number: position + 1, startMs: Int(segment.startMs), durationMs: Int(segment.endMs - segment.startMs))
        }
        let lengths = index.segments.map { Int(($0.end ?? fileLength - 1) - $0.start + 1) }
        let source = SABRSegments(file: self, segments: segments, lengths: lengths)
        return VideoTrack(webM: index, format: format.description, hdr: hdr, segments: source)
    }
}
