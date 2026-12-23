import Foundation

/// The bytes of one piece of a file, passed on once each, however often its download starts over.
struct PassedOnBytes {
    /// How many `receive` has got.
    private(set) var count = 0
    /// How many the running download has brought.
    private(set) var arrived = 0

    /// The next download brings the piece from its first byte.
    mutating func startOver() { arrived = 0 }

    /// Passes on what is new in `bytes`, the running download's next ones.
    mutating func pass(on bytes: Data, to receive: (Data) async throws -> Void) async throws {
        let new = bytes.dropFirst(count - arrived)
        arrived += bytes.count
        guard !new.isEmpty else { return }
        try await receive(new)
        count += new.count
    }
}
