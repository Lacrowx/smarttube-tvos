import Foundation

// MARK: - VideoStateStore
//
// Persists per-video watch position and progress fraction across sessions.

public actor VideoStateStore: UserDefaultsBackedStore {

    // MARK: - State

    public struct State: Codable, Sendable {
        /// Saved playback position in seconds.
        public var position: TimeInterval
        /// Fraction watched: 0.0 – 1.0
        public var watchedFraction: Double
        /// When this entry was last updated (used for pruning old entries).
        public var timestamp: Date

        public init(position: TimeInterval, watchedFraction: Double) {
            self.position = position
            self.watchedFraction = watchedFraction
            self.timestamp = Date()
        }
    }

    // MARK: - Singleton

    public static let shared = VideoStateStore()

    // MARK: - Private

    static let defaultsKey = "st_video_states"
    private static let maxEntries = 1_000

    private var states: [String: State] = [:]
    let defaults: UserDefaults

    private init() {
        self.defaults = .standard
        if let loaded = Self.loadFrom(.standard) { states = loaded }
    }

    /// Test-only: a unique `suiteName` isolates the store.
    init(suiteName: String) {
        self.defaults = UserDefaults(suiteName: suiteName) ?? .standard
        if let loaded = Self.loadFrom(self.defaults) { states = loaded }
    }

    // MARK: - Public API

    public func state(for videoId: String) -> State? {
        states[videoId]
    }

    /// Persists watch position, except near the start (< 5 s). From 95 % on (Android's
    /// RESTORE_POSITION_PERCENTS) the video is kept as finished, to start from the top: without
    /// an entry the account's older progress would put it back in Continue Watching. Opening a
    /// finished video and leaving it at once keeps it finished.
    public func save(videoId: String, position: TimeInterval, duration: TimeInterval) {
        let fraction = duration > 1 ? min(position / duration, 1.0) : 0.0
        if fraction >= 0.95 {
            states[videoId] = State(position: 0, watchedFraction: 1)
            prune()
        } else if position > 5 {
            states[videoId] = State(position: position, watchedFraction: fraction)
            prune()
        } else if states[videoId]?.watchedFraction != 1 {
            states.removeValue(forKey: videoId)
        }
        persist()
        NotificationCenter.default.post(name: .watchPositionDidSave, object: self)
    }

    public func clear(videoId: String) {
        states.removeValue(forKey: videoId)
        persist()
    }

    // MARK: - UserDefaultsBackedStore

    func encodedValue() -> [String: State] { states }

    // MARK: - Persistence

    private func prune() {
        guard states.count > Self.maxEntries else { return }
        let sorted = states.sorted { $0.value.timestamp < $1.value.timestamp }
        sorted.prefix(states.count - Self.maxEntries).forEach { states.removeValue(forKey: $0.key) }
    }
}
