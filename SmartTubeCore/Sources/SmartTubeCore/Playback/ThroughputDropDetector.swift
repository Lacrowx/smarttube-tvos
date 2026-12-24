import Foundation

/// Spots a stream whose connection was fast and then got stuck at a fraction of that, too slow
/// for the quality that was playing. YouTube sometimes does this to one connection for minutes,
/// while a new connection to it stays fast.
public struct ThroughputDropDetector: Sendable {
    /// Running totals for the player item, as its access log counts them.
    public struct Reading: Sendable {
        public let bytes: Int64
        public let transferSeconds: Double
        /// Bits per second of the variant playing now.
        public let playingBitrate: Double

        public init(bytes: Int64, transferSeconds: Double, playingBitrate: Double) {
            self.bytes = bytes
            self.transferSeconds = transferSeconds
            self.playingBitrate = playingBitrate
        }
    }

    /// Seconds between readings.
    public static let interval: TimeInterval = 5
    /// Slow readings in a row before the connection counts as stuck.
    static let slowReadings = 4
    /// A reading with fewer bytes than this is too small to measure.
    static let minimumBytes: Int64 = 100_000

    private var last = Reading(bytes: 0, transferSeconds: 0, playingBitrate: 0)
    private var fastest = 0.0
    private var slowCount = 0
    /// The best quality this item has played, in bits per second.
    public private(set) var bestBitrate = 0.0
    /// The last measured speed, in bits per second.
    public private(set) var speed = 0.0

    public init() {}

    /// Takes the next reading. True when the connection has become stuck, and again after as many slow readings.
    public mutating func isStuckSlow(after reading: Reading) -> Bool {
        let bytes = reading.bytes - last.bytes
        let seconds = reading.transferSeconds - last.transferSeconds
        bestBitrate = max(bestBitrate, reading.playingBitrate)
        guard bytes >= Self.minimumBytes, seconds > 0 else { return false }
        last = reading
        speed = Double(bytes) * 8 / seconds
        fastest = max(fastest, speed)
        slowCount = speed < bestBitrate && speed < fastest / 4 ? slowCount + 1 : 0
        guard slowCount >= Self.slowReadings else { return false }
        slowCount = 0
        return true
    }
}
