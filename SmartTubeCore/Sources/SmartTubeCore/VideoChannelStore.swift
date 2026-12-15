import Foundation
import Observation
import os

private let channelLog = Logger(subsystem: appSubsystem, category: "VideoChannel")

// MARK: - VideoChannelStore
//
// The channel of a video whose feed doesn't name it: the TV home feed only has it in each tile's
// long-press panel, one request per video. Cards ask for it when they get focus, so their menu
// can offer the channel's actions.

@MainActor
@Observable
public final class VideoChannelStore {
    public static let shared = VideoChannelStore()

    /// Looked-up channels by video ID.
    private var channelIds: [String: String] = [:]
    @ObservationIgnored private var lookups: [String: Task<Void, Never>] = [:]

    public init() {}

    /// The channel of `video`, from its feed or looked up.
    public func channelId(of video: Video) -> String? {
        if let channelId = video.channelId, !channelId.isEmpty { return channelId }
        return channelIds[video.id]
    }

    /// Looks up the channel of `video` unless it is known or can't be looked up (one request at a
    /// time per video). A lookup goes on when its caller is cancelled: opening the menu takes the
    /// focus off the card that asked.
    public func loadChannelIfNeeded(of video: Video, api: any InnerTubeAPIProtocol) async {
        guard channelId(of: video) == nil, let panel = video.feedbackPanel else { return }
        if let lookup = lookups[video.id] {
            await lookup.value
            return
        }
        let lookup = Task {
            do {
                channelIds[video.id] = try await api.fetchFeedbackPanelTokens(panel).channelId
            } catch {
                channelLog.error(
                    "no channel for \(video.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            lookups[video.id] = nil
        }
        lookups[video.id] = lookup
        await lookup.value
    }
}
