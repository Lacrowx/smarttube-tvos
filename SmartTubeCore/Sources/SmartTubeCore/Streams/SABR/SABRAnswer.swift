import Foundation

/// Reads what comes back for a `SABRStream` request while it arrives. AVPlayer has to get the media at that
/// pace: it judges the connection by it, and gives up on a segment that sends nothing for some seconds.
public struct SABRAnswer {
    public enum Media: Equatable, Sendable {
        /// A live stream's segments don't say their length.
        case begins(length: Int?)
        case bytes(Data)
        /// All of `length` was there. An answer that stops without this was cut off.
        case ends
    }

    /// Why an answer had no media.
    public enum Refusal: Error, Equatable {
        /// YouTube sends no media until the app proves what it is. It won't change its mind for this stream.
        case attestationRequired
        /// The same request goes to this address instead.
        case movedTo(URL)
        /// No media yet: ask again after the wait.
        case retry(afterMs: Int)
        /// YouTube wants the video's player answer to be asked for anew.
        case streamEnded
        case refused(String)
        /// Not what was asked for, without a reason.
        case unexplained
    }

    private enum PartType {
        static let mediaHeader = 20
        static let media = 21
        static let mediaEnd = 22
        static let liveHead = 31
        static let nextRequestPolicy = 35
        static let redirect = 43
        static let error = 44
        static let reloadPlayerAnswer = 46
        static let protectionStatus = 58
    }

    private let piece: SABRStream.Piece
    private let format: SABRStream.FormatID
    private var reader = UMPReader()
    private var wanted: (id: Int, missing: Int?)?
    private var notices: [Int: ProtobufMessage] = [:]

    public init(to piece: SABRStream.Piece, of format: SABRStream.Format) {
        self.piece = piece
        self.format = format.id
    }

    /// What `data`, the next bytes of the answer, has of the piece asked for.
    public mutating func media(in data: Data) -> [Media] {
        reader.parts(in: data).compactMap { media(in: $0) }
    }

    private mutating func media(in part: UMPReader.Part) -> Media? {
        switch part.type {
        case PartType.mediaHeader:
            guard let header = MediaHeader(part.payload), header.format == format, header.isOf(piece) else {
                return nil
            }
            wanted = (header.id, header.length)
            return .begins(length: header.length)
        case PartType.media:
            var payload = part.payload
            guard let wanted, UMPReader.popInteger(&payload) == wanted.id else { return nil }
            self.wanted?.missing = wanted.missing.map { $0 - payload.count }
            return .bytes(payload)
        case PartType.mediaEnd:
            var payload = part.payload
            guard let wanted, UMPReader.popInteger(&payload) == wanted.id, wanted.missing ?? 0 == 0 else { return nil }
            return .ends
        default:
            notices[part.type] = ProtobufMessage(part.payload)
            return nil
        }
    }

    private enum ProtectionStatus {
        static let pending = 2
        static let required = 3
    }
    private var protectionStatus: Int { notices[PartType.protectionStatus]?.number(1) ?? 0 }

    /// Media stops about a minute in, or has already: a stream that says so with its first answer isn't worth starting.
    public var asksForAttestation: Bool { protectionStatus >= ProtectionStatus.pending }

    public var liveHead: SABRStream.LiveHead? {
        guard let head = notices[PartType.liveHead], let start = head.number(4) else { return nil }
        func ms(ticks: Int, perSecond: Int) -> Int? {
            guard let ticks = head.number(ticks), let perSecond = head.number(perSecond), perSecond > 0 else {
                return nil
            }
            return Int(Double(ticks) / Double(perSecond) * 1000)
        }
        return SABRStream.LiveHead(
            startMs: start, earliestMs: ms(ticks: 12, perSecond: 13) ?? 0,
            isWhole: ms(ticks: 14, perSecond: 15).map { $0 >= start } ?? false)
    }

    public var refusal: Refusal {
        if protectionStatus == ProtectionStatus.required { return .attestationRequired }
        if let error = notices[PartType.error] { return .refused(error.text(1) ?? "unknown") }
        if notices[PartType.reloadPlayerAnswer] != nil { return .streamEnded }
        if let address = notices[PartType.redirect]?.text(1).flatMap(URL.init) { return .movedTo(address) }
        if let wait = notices[PartType.nextRequestPolicy]?.number(4) { return .retry(afterMs: wait) }
        return .unexplained
    }
}

private struct MediaHeader {
    let id: Int
    let format: SABRStream.FormatID
    let isFileHeader: Bool
    let segment: Int?
    let length: Int?

    init?(_ data: Data) {
        guard let message = ProtobufMessage(data), let format = message.message(13), let itag = format.number(1)
        else { return nil }
        id = message.number(1) ?? 0
        self.format = SABRStream.FormatID(itag: itag, lastModified: format.number(2), tags: format.text(3))
        isFileHeader = message.number(8) == 1
        segment = message.number(9)
        length = message.number(14)
    }

    func isOf(_ piece: SABRStream.Piece) -> Bool {
        switch piece {
        case .header: isFileHeader
        case .segment(let wanted): !isFileHeader && segment == wanted.number
        case .moment: !isFileHeader
        case .liveHead: false
        }
    }
}
