import Foundation

// MARK: - Writing

extension Data {
    /// Encode a varint tag + varint value: `(fieldNumber << 3) | 0`, then the value.
    mutating func appendVarintField(fieldNumber: Int, value: Int) {
        appendVarint(UInt64((fieldNumber << 3) | 0))
        appendVarint(UInt64(value))
    }

    /// Encode a length-delimited tag + embedded bytes: `(fieldNumber << 3) | 2`, length, bytes.
    mutating func appendLenField(fieldNumber: Int, value: Data) {
        appendVarint(UInt64((fieldNumber << 3) | 2))
        appendVarint(UInt64(value.count))
        append(value)
    }

    /// Append a base-128 (LEB128) varint.
    mutating func appendVarint(_ value: UInt64) {
        var v = value
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            append(byte)
        } while v != 0
    }
}

// MARK: - Reading

/// The varint and length-delimited fields of one message; a repeated field keeps its last value.
struct ProtobufMessage {
    private var numbers: [Int: Int] = [:]
    private var payloads: [Int: Data] = [:]

    /// Nil when `data` isn't a complete message.
    init?(_ data: Data) {
        var bytes = data[...]
        while !bytes.isEmpty {
            guard let tag = bytes.popVarint(), let field = Int(exactly: tag >> 3) else { return nil }
            switch tag & 7 {
            case 0:
                guard let value = bytes.popVarint() else { return nil }
                numbers[field] = Int(truncatingIfNeeded: value)
            case 1:
                guard bytes.popBytes(8) != nil else { return nil }
            case 2:
                guard let length = bytes.popVarint(), let payload = bytes.popBytes(Int(clamping: length))
                else { return nil }
                payloads[field] = payload
            case 5:
                guard bytes.popBytes(4) != nil else { return nil }
            default: return nil
            }
        }
    }

    func number(_ field: Int) -> Int? { numbers[field] }
    func bytes(_ field: Int) -> Data? { payloads[field] }
    func text(_ field: Int) -> String? { payloads[field].flatMap { String(data: $0, encoding: .utf8) } }
    func message(_ field: Int) -> ProtobufMessage? { payloads[field].flatMap(ProtobufMessage.init) }
}

extension Data {
    mutating func popBytes(_ count: Int) -> Data? {
        guard count >= 0, count <= self.count else { return nil }
        defer { self = dropFirst(count) }
        return prefix(count)
    }

    fileprivate mutating func popVarint() -> UInt64? {
        var value: UInt64 = 0
        for shift in stride(from: UInt64(0), to: 64, by: 7) {
            guard let byte = popFirst() else { return nil }
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
        }
        return nil
    }
}
