import Foundation

// MARK: - CachedVideoData

/// A snapshot of whatever pre-fetched data is available for a video.
/// Fields that are `nil` were not cached or have expired — callers must fetch those live.
/// Fields in `staleFields` have data but are past their TTL — callers can use the stale
/// value immediately and revalidate in the background (stale-while-revalidate pattern).
public struct CachedVideoData: Sendable {

    /// SWR-eligible data types. `playerInfo` and `trackingURLs` are NOT SWR-eligible
    /// (CDN/token-bound — stale stream URLs cause 403; stale tokens cause auth failures).
    public enum DataType: CaseIterable, Sendable {
        case nextInfo, endCards, sponsorSegments, deArrowBranding
    }

    public let playerInfo: PlayerInfo?
    public let trackingURLs: PlaybackTrackingURLs??  // outer nil = not cached, inner nil = cached as "no URLs"
    public let nextInfo: NextInfo?
    public let endCards: [EndCard]?
    public let sponsorSegments: [SponsorSegment]?
    public let deArrowBranding: DeArrowService.BrandingInfo?
    /// Data types that are present but past their TTL. Non-empty means the value was
    /// returned stale and a background revalidation fetch should be scheduled.
    public var staleFields: Set<DataType>

    /// True when every field that is required for instant playback start is fresh.
    public var isComplete: Bool {
        playerInfo != nil && nextInfo != nil && sponsorSegments != nil
    }

    /// Nothing is cached for the video.
    var isEmpty: Bool {
        playerInfo == nil && trackingURLs == nil && nextInfo == nil && endCards == nil && sponsorSegments == nil
            && deArrowBranding == nil
    }

    public init(
        playerInfo: PlayerInfo?,
        trackingURLs: PlaybackTrackingURLs??,
        nextInfo: NextInfo?,
        endCards: [EndCard]?,
        sponsorSegments: [SponsorSegment]?,
        deArrowBranding: DeArrowService.BrandingInfo?,
        staleFields: Set<DataType>
    ) {
        self.playerInfo = playerInfo
        self.trackingURLs = trackingURLs
        self.nextInfo = nextInfo
        self.endCards = endCards
        self.sponsorSegments = sponsorSegments
        self.deArrowBranding = deArrowBranding
        self.staleFields = staleFields
    }
}
