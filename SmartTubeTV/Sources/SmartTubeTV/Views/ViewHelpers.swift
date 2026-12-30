import SmartTubeCore
import SwiftUI

// MARK: - ShortsPresentation
//
// Identifiable item for presenting ShortsPlayerView with fullScreenCover.

struct ShortsPresentation: Identifiable {
    let id = UUID()
    let videos: [Video]
    let startIndex: Int
}

// MARK: - PlayerPage
//
// The page the player shows over itself (More › Go to Channel, or an end card's playlist).

/// A page opened over the player: a channel, or a playlist from an end card.
enum PlayerPage: Identifiable, Hashable {
    case channel(id: String)
    case playlist(id: String, title: String)

    var id: String {
        switch self {
        case .channel(let id): "channel.\(id)"
        case .playlist(let id, _): "playlist.\(id)"
        }
    }
}

// MARK: - Shared layout constants

let videoGridRowSpacing: CGFloat = 40

// MARK: - Focused list rows

extension View {
    /// tvOS: a focused List or Form row grows past the list's edges, and a list that clips its
    /// content cuts the row's rounded ends off square. Use on every List and Form tvOS shows.
    func unclippedFocusedRows() -> some View {
        scrollClipDisabled()
    }
}

// MARK: - Accent color

extension AppSettings.AccentColorChoice {
    /// `nil` falls back to the `AccentColor` asset.
    public var color: Color? {
        switch self {
        case .system: return nil
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .mint: return .mint
        case .teal: return .teal
        case .blue: return .blue
        case .indigo: return .indigo
        case .purple: return .purple
        case .pink: return .pink
        }
    }

    /// The colour this choice tints with: its own, else red. For a tint that takes a colour, such
    /// as a glass effect's, where `nil` would mean no tint at all. Not the `AccentColor` asset's:
    /// with a colour there, every toggle and plain button label in the app turned red too.
    var resolved: Color { color ?? .red }

    /// White text on its full colour is hard to read.
    var isBright: Bool { self == .yellow || self == .mint }

    /// A label's colour on this colour, filled in full.
    var labelColor: Color { isBright ? .black : .white }

    var displayName: String {
        switch self {
        case .system: return String(localized: "Default")
        case .red: return String(localized: "Red")
        case .orange: return String(localized: "Orange")
        case .yellow: return String(localized: "Yellow")
        case .green: return String(localized: "Green")
        case .mint: return String(localized: "Mint")
        case .teal: return String(localized: "Teal")
        case .blue: return String(localized: "Blue")
        case .indigo: return String(localized: "Indigo")
        case .purple: return String(localized: "Purple")
        case .pink: return String(localized: "Pink")
        }
    }

    /// Pre-tinted, because Picker menus re-tint template images with the current accent. A drawn
    /// dot, not the SF Symbol: tvOS pickers draw a symbol in the label colour (black when
    /// focused) whatever its rendering mode.
    var swatch: Image {
        let dot = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { _ in
            UIColor(resolved).setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: 24, height: 24)).fill()
        }
        return Image(uiImage: dot.withRenderingMode(.alwaysOriginal)).renderingMode(.original)
    }
}

extension EnvironmentValues {
    /// The accent colour chosen in Settings, for cards, which don't observe every setting.
    @Entry var accentChoice = AppSettings.AccentColorChoice.system
}

// MARK: - DownloadAlertItem

/// Alert payload for the result of a card's context-menu action (e.g. Watch Later).
struct DownloadAlertItem: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

// MARK: - AppSymbol
//
// Single source of truth for SF Symbol names used across the app.
// Use these constants instead of raw strings in Image(systemName:) and Label(..., systemImage:).

enum AppSymbol {
    // MARK: - Navigation tabs
    static let home = "house.fill"
    static let search = "magnifyingglass"
    static let subscriptions = "play.rectangle.on.rectangle"
    static let channels = "person.2"
    static let channel = "person.crop.circle.fill"
    static let live = "dot.radiowaves.left.and.right"
    static let settings = "gearshape.fill"

    // MARK: - Navigation / chevrons
    static let chevronLeft = "chevron.left"
    static let chevronRight = "chevron.right"
    static let chevronDown = "chevron.down"
    /// These two turn around in Arabic.
    static let chevronBackward = "chevron.backward"
    static let chevronForward = "chevron.forward"

    // MARK: - Playback controls
    static let previousTrack = "backward.end.fill"
    static let nextTrack = "forward.end.fill"
    static let nextChapter = "forward.end.alt.fill"
    static let thumbsUp = "hand.thumbsup"
    static let thumbsUpFilled = "hand.thumbsup.fill"
    static let thumbsDown = "hand.thumbsdown"

    // MARK: - Player menus (tvOS transport bar)
    static let captions = "captions.bubble"
    static let comments = "bubble.left.and.bubble.right"
    static let audioLanguage = "globe"
    static let quality = "film.stack"
    static let stats = "chart.bar.xaxis"
    static let more = "ellipsis.circle"
    static let sleepTimer = "moon.zzz"
    static let shuffle = "shuffle"

    // MARK: - Actions
    static let checkmark = "checkmark"
    static let update = "arrow.down.circle"
    static let watchLater = "clock.badge"
    static let addToPlaylist = "rectangle.stack.badge.plus"
    static let subscribe = "person.crop.circle.badge.plus"
    static let unsubscribe = "person.crop.circle.badge.minus"
    static let subscribed = "person.crop.circle.badge.checkmark"
    static let audioOnly = "waveform.circle"
    static let blockChannel = "person.slash"
    static let moveToPlaylist = "arrow.right.circle"
    static let addToQueue = "text.badge.plus"
    static let playNext = "text.insert"
    static let notInterested = "hand.raised"
    static let follow = "bell"
    static let unfollow = "bell.slash"

    // MARK: - Status / info
    static let warning = "exclamationmark.triangle.fill"
    static let clock = "clock"
    /// A card's badge: saved to Watch Later in this app.
    static let savedToWatchLater = "bookmark.fill"
    static let views = "eye"
    static let published = "calendar"
    static let qrcode = "qrcode"
    static let phone = "iphone"
    static let sourceCode = "chevron.left.forwardslash.chevron.right"
    static let deleteBackward = "delete.left"
    static let playlistEmpty = "list.bullet.rectangle"

    // MARK: - People / account
    static let personCircle = "person.crop.circle"
    static let personRectangle = "person.crop.rectangle"
    static let personCircleQuestion = "person.crop.circle.badge.questionmark"
    static let personFill = "person.fill"

    // MARK: - Content
    static let stackLayers = "square.stack"
    static let queue = "list.number"
    static let watchLaterPlaylist = "clock.fill"
    static let likedPlaylist = "hand.thumbsup.fill"
    static let followChannels = "person.badge.plus"
    static let trash = "trash"
    static let tvMediabox = "tv.and.mediabox"
    static let tvPlay = "play.tv"

    // MARK: - tvOS Home
    static let play = "play.fill"
    static let seeAll = "square.grid.2x2"
    static let filter = "line.3.horizontal.decrease"
    static let shorts = "bolt.fill"
    static let recommended = "sparkles"
    static let addToHome = "house"
    static let isOnHome = "house.fill"
    static let moveRow = "arrow.up.and.down"
    static let hidden = "eye.slash"
    static let region = "globe"

    // MARK: - tvOS sidebar
    static let addToSidebar = "pin"
    static let isInSidebar = "pin.fill"
    static let pinnedVideo = "play.rectangle"

    // MARK: - tvOS Settings categories
    static let skipSegment = "forward.end.alt"
    static let undoSkip = "arrow.uturn.backward"
    static let appearance = "paintbrush"
    static let info = "info.circle"
    static let playbackCheck = "stethoscope"
    static let checkPassed = "checkmark.circle.fill"
    static let checkFailed = "xmark.octagon.fill"
    static let checkSkipped = "minus.circle"

    // MARK: - Player end screen
    static let endScreenChoose = "arrow.left.arrow.right"
}

// MARK: - AccessibilityID
//
// Accessibility identifiers used by the UI tests. New identifiers go here; older views still
// use string literals.

enum AccessibilityID {
    // MARK: Sidebar
    static let sidebarAccount = "sidebar.account"
    static let sidebarPageLabel = "sidebar.pageLabel"
    static let addToSidebarButton = "sidebar.addToSidebarButton"

    // MARK: Library
    static func library(_ section: String) -> String { "library.\(section)" }

    // MARK: tvOS Home
    static let homeFeed = "home.feed"
    static let homeFeatured = "home.featured"
    static let homeFeaturedPlay = "home.featured.play"
    static let homeRefreshing = "home.refreshing"
    static let settingsPageHeader = "settings.pageHeader"
    static let channelFilterPicker = "channel.filterPicker"
    static let channelSponsorBlockButton = "channel.sponsorBlockButton"
    static let channelSubscribeButton = "channel.subscribeButton"
    static let channelFollowButton = "channel.followButton"
    static func homeRowSeeAll(_ rowId: String) -> String { "home.row.\(rowId).seeAll" }
    static let homeSignInBanner = "home.signInBanner"
    static let homeRecommendedAge = "home.recommendedAge"
    static let addToHomeButton = "home.addToHomeButton"
    static func homeRow(_ rowId: String) -> String { "home.row.\(rowId)" }

    // MARK: Live
    static let live = "live"
    static let liveEmpty = "live.empty"
    static let liveRegion = "live.region"

    // MARK: Search
    static let searchResults = "search.results"
    static let searchFilterBar = "search.filterBar"

    // MARK: tvOS Settings
    static let settingsHomeLayoutLink = "settings.homeLayoutLink"
    static let settingsTopShelfLink = "settings.topShelfLink"
    static let settingsTopShelfMixed = "settings.topShelfMixed"
    static func settingsTopShelfSpot(_ index: Int) -> String { "settings.topShelfSpot.\(index)" }
    static func settingsTopShelfRow(_ rowId: String) -> String { "settings.topShelfRow.\(rowId)" }
    static let settingsShowFeatured = "settings.showFeatured"
    static func settingsHomeRow(_ rowId: String) -> String { "settings.homeRow.\(rowId)" }
    static let settingsCardSize = "settings.cardSize"
    static let settingsHighResThumbnails = "settings.highResThumbnails"
    static let settingsHomeSeeAllPosition = "settings.homeSeeAllPosition"
    static let settingsHomeGridColumns = "settings.homeGridColumns"
    static let settingsAddHomeChannel = "settings.addHomeChannel"
    static let settingsAddHomePlaylist = "settings.addHomePlaylist"
    static let settingsAddHomeTopic = "settings.addHomeTopic"
    static let settingsHomeTopicField = "settings.homeTopicField"
    static let settingsHomeTopicAdd = "settings.homeTopicAdd"
    static let settingsHomeTopicPeriod = "settings.homeTopicPeriod"
    static func settingsEditHomeRow(_ rowId: String) -> String { "settings.editHomeRow.\(rowId)" }
    static let settingsHomeRowName = "settings.homeRowName"
    static let settingsHomeRowSave = "settings.homeRowSave"
    static let settingsSidebarLink = "settings.sidebarLink"
    static let settingsSidebarGroupsPinned = "settings.sidebarGroupsPinned"
    static func settingsSidebarEntry(_ entryId: String) -> String { "settings.sidebarEntry.\(entryId)" }
    static let settingsAddSidebarChannel = "settings.addSidebarChannel"
    static let settingsAddSidebarPlaylist = "settings.addSidebarPlaylist"
    static let settingsAddSidebarVideo = "settings.addSidebarVideo"
    static func settingsCategory(_ category: String) -> String { "settings.category.\(category)" }
    static let settingsCheckForUpdates = "settings.checkForUpdates"
    static let settingsRunPlaybackCheck = "settings.runPlaybackCheck"
    static let settingsRecordAnswers = "settings.recordYouTubeAnswers"
    static func settingsPlaybackCheckFinding(_ title: String) -> String { "settings.playbackCheck.\(title)" }
    static let settingsPhonePage = "settings.phonePage"
    static let settingsDisconnectPhones = "settings.disconnectPhones"
    static let settingsSendToDevice = "settings.sendToDevice"
    static let phoneCode = "phone.code"
    static let settingsPlaybackSpeed = "settings.playbackSpeed"
    static let settingsRememberSpeedPerChannel = "settings.rememberSpeedPerChannel"
    static let settingsChannelSettingsLink = "settings.channelSettingsLink"
    static let settingsBlockedChannels = "settings.blockedChannels"
    static let settingsHideAIChannels = "settings.hideAIChannelsToggle"
    static let settingsMoreResolutionBadges = "settings.moreResolutionBadgesToggle"
    static let settingsAIChannelList = "settings.aiChannelListRow"
    static func settingsChannelRow(_ channelId: String) -> String { "settings.channelRow.\(channelId)" }

    // MARK: tvOS updates
    static let updateTitle = "update.title"
    static let updateInstall = "update.install"
    static let updateInstalled = "update.installed"
    static let updateAddress = "update.address"

    // MARK: Player
    static let playerEndScreen = "player.endScreen"
    static let playerSegmentButton = "player.segmentButton"
    static let playerSignIn = "player.signIn"
    static let playerStatsForNerds = "player.statsForNerds"
    static func playerEndCard(_ cardId: String) -> String { "player.endCard.\(cardId)" }
    static let settingsEndCards = "settings.endCards"
    static let settingsWhenVideoEnds = "settings.whenVideoEnds"

    // MARK: Cards
    static func videoCard(_ videoId: String) -> String { "video.card.\(videoId)" }
    static func shortsCard(_ videoId: String) -> String { "shorts.card.\(videoId)" }
    static func playlistCard(_ playlistId: String) -> String { "playlist.card.\(playlistId)" }
    static func channelCard(_ channelId: String) -> String { "channel.card.\(channelId)" }
}
