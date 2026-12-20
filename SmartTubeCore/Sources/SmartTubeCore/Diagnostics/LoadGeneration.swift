// MARK: - LoadGeneration

/// The load the running task works for, so a log line or a journal entry written deep inside a
/// request can name it. Set by `PlaybackViewModel.task(forLoad:)`; nil in a task not started for
/// a load.
public struct LoadGeneration: Sendable, Equatable {
    /// One more than the load before it.
    public let number: Int
    public let videoId: String

    public init(number: Int, videoId: String) {
        self.number = number
        self.videoId = videoId
    }

    @TaskLocal public static var current: LoadGeneration?

    /// What every log line of the running load starts with; empty outside a load.
    public static var logPrefix: String {
        current.map { "[load \($0.number) · \($0.videoId)] " } ?? ""
    }
}
