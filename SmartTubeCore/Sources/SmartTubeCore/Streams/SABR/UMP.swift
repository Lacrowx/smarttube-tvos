import Foundation

/// The framing of a SABR answer: parts one after another, each with its type, its size and its bytes.
struct UMPReader {
    struct Part: Equatable {
        let type: Int
        let payload: Data
    }

    /// The start of a part whose end hasn't arrived.
    private var rest = Data()

    /// The parts complete with `data`, which goes on where the last call's ended.
    mutating func parts(in data: Data) -> [Part] {
        var unread = rest + data
        var parts: [Part] = []
        while let (part, following) = Self.firstPart(of: unread) {
            parts.append(part)
            unread = following
        }
        rest = Data(unread)
        return parts
    }

    private static func firstPart(of data: Data) -> (Part, following: Data)? {
        var data = data
        guard let type = popInteger(&data), let size = popInteger(&data), let payload = data.popBytes(size)
        else { return nil }
        return (Part(type: type, payload: payload), data)
    }

    /// Not protobuf's varint: the first byte's leading ones say how many bytes follow, and its other
    /// bits are the lowest of the number.
    static func popInteger(_ data: inout Data) -> Int? {
        guard let first = data.popFirst() else { return nil }
        let following = min((~first).leadingZeroBitCount, 4)
        guard let bytes = data.popBytes(following) else { return nil }
        let higher = bytes.reversed().reduce(0) { $0 << 8 | Int($1) }
        guard following < 4 else { return higher }
        let ownBits = 7 - following
        return higher << ownBits | Int(first) & (1 << ownBits - 1)
    }
}
