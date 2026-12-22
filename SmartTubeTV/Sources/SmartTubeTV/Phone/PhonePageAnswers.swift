import Foundation
import SmartTubeCore

// MARK: - PhonePageAnswers

/// Answers the requests of the phone page. The page itself holds nothing private; everything else
/// needs the key of the QR code, and the settings also the Settings PIN when there is one.
@MainActor
final class PhonePageAnswers {
    private struct OpenPlayer { weak var viewModel: PlaybackViewModel? }

    private unowned let page: PhonePage
    private let api: any InnerTubeAPIProtocol
    private let settings: SettingsStore
    private let auth: AuthService
    private let localSubscriptions: LocalSubscriptionStore
    private var players: [OpenPlayer] = []
    private struct Unlock {
        let pinHash: String
        var lastUsed: ContinuousClock.Instant
    }
    private static let unlockLifetime: Duration = .seconds(600)
    /// By the token a phone got for typing the Settings PIN.
    private var unlocks: [String: Unlock] = [:]
    var now: () -> ContinuousClock.Instant = { .now }

    init(
        page: PhonePage, api: any InnerTubeAPIProtocol, settings: SettingsStore, auth: AuthService,
        localSubscriptions: LocalSubscriptionStore
    ) {
        self.page = page
        self.api = api
        self.settings = settings
        self.auth = auth
        self.localSubscriptions = localSubscriptions
    }

    /// A player can open over another, which plays on once that closes.
    func playerOpened(_ viewModel: PlaybackViewModel) {
        players.removeAll { $0.viewModel == nil || $0.viewModel === viewModel }
        players.append(OpenPlayer(viewModel: viewModel))
    }

    // MARK: Routes

    func response(to request: PhoneHTTPRequest) async -> PhoneHTTPResponse {
        guard request.isForPrivateAddress else { return .notFound }
        if request.method == "GET", request.path == "/" { return PhonePageDocument.response() }
        guard request.headers["x-key"] == page.key else { return .unauthorized }
        switch (request.method, request.path) {
        case ("GET", "/api/now"): return .json(nowPlaying)
        case ("GET", "/api/comments"): return await comments(request.query)
        case ("GET", "/api/chat"): return await chat(request.query)
        case ("POST", "/api/unlock"): return unlock(request)
        case (_, "/api/settings"), (_, "/api/library"), (_, "/api/backup"):
            guard isUnlocked(request) else { return .locked }
            return await settingsResponse(to: request)
        default: return .notFound
        }
    }

    private func settingsResponse(to request: PhoneHTTPRequest) async -> PhoneHTTPResponse {
        switch (request.method, request.path) {
        case ("GET", "/api/settings"):
            // Not awaited: the page shows them the next time.
            Task { [settings, api] in await settings.fetchMissingSpeedChannelNames(from: api) }
            return .json(PhoneSettings(settings.settings))
        case ("POST", "/api/settings"):
            guard let change = try? JSONDecoder().decode(PhoneSettingsChange.self, from: request.body) else {
                return .badRequest
            }
            change.apply(to: settings)
            return .json(PhoneSettings(settings.settings))
        case ("GET", "/api/backup"):
            return .json(
                SettingsBackup(settings.settings, followedChannels: await localSubscriptions.allChannels()))
        case ("POST", "/api/backup"):
            guard let backup = try? JSONDecoder().decode(SettingsBackup.self, from: request.body) else {
                return .badRequest
            }
            await backup.restore(to: settings, localSubscriptions)
            return .json(PhoneSettings(settings.settings))
        case ("GET", "/api/library"): return await library(request.query["kind"])
        default: return .notFound
        }
    }

    // MARK: Settings PIN

    private struct PIN: Decodable { let pin: String }
    private struct Unlocked: Encodable { let token: String }
    private struct Failure: Encodable { let message: String }

    private func isUnlocked(_ request: PhoneHTTPRequest) -> Bool {
        guard let hash = settings.settings.settingsPINHash else { return true }
        guard let token = request.headers["x-unlock"], let unlock = unlocks[token], unlock.pinHash == hash,
            now() - unlock.lastUsed < Self.unlockLifetime
        else { return false }
        unlocks[token]?.lastUsed = now()
        return true
    }

    /// Like the Apple TV's own Settings, which ask for the PIN again after the app was left.
    func lockSettings() {
        unlocks = [:]
    }

    private func unlock(_ request: PhoneHTTPRequest) -> PhoneHTTPResponse {
        guard let typed = try? JSONDecoder().decode(PIN.self, from: request.body),
            let hash = settings.settings.settingsPINHash
        else { return .badRequest }
        if let message = SettingsPINCheck.error(for: typed.pin, expectedHash: hash) {
            return .json(Failure(message: message))
        }
        let token = UUID().uuidString
        unlocks[token] = Unlock(pinHash: hash, lastUsed: now())
        return .json(Unlocked(token: token))
    }

    // MARK: The playing video

    private struct NowPlaying: Encodable {
        var videoId: String?
        var title: String?
        var channel: String?
        var isLive = false
    }

    private var nowPlaying: NowPlaying {
        guard let viewModel = players.last(where: { $0.viewModel != nil })?.viewModel,
            let video = viewModel.currentVideo
        else { return NowPlaying() }
        return NowPlaying(
            videoId: video.id, title: viewModel.displayTitle.isEmpty ? video.title : viewModel.displayTitle,
            channel: viewModel.currentChannelTitle, isLive: viewModel.playerInfo?.isLiveNow ?? video.isLive)
    }

    private func comments(_ query: [String: String]) async -> PhoneHTTPResponse {
        do {
            if let more = query["more"] {
                return .json(PhoneComments(try await api.fetchMoreComments(continuation: more)))
            }
            guard let videoId = query["video"] else { return .badRequest }
            return .json(PhoneComments(try await api.fetchComments(videoId: videoId)))
        } catch {
            return .youTubeFailed
        }
    }

    private func chat(_ query: [String: String]) async -> PhoneHTTPResponse {
        do {
            if let more = query["more"] {
                return .json(PhoneChat(try await api.fetchMoreLiveChat(continuation: more)))
            }
            guard let videoId = query["video"] else { return .badRequest }
            return .json(PhoneChat(try await api.fetchLiveChat(videoId: videoId)))
        } catch {
            return .youTubeFailed
        }
    }

    // MARK: Rows for Home and entries for the sidebar

    struct LibraryItem: Encodable {
        let id: String
        let title: String
        /// The `PhoneSettings.LayoutRow` it becomes, on Home or in the sidebar.
        let rowId: String

        static func channel(_ id: String, _ title: String) -> Self {
            Self(id: id, title: title, rowId: HomeRowSource.channel(id: id, title: title).id)
        }
        static func playlist(_ id: String, _ title: String) -> Self {
            Self(id: id, title: title, rowId: HomeRowSource.playlist(id: id, title: title).id)
        }
    }

    /// The channels or playlists that can be a row of Home or an entry of the sidebar.
    private func library(_ kind: String?) async -> PhoneHTTPResponse {
        do {
            switch kind {
            case "channel":
                let channels =
                    auth.isSignedIn
                    ? try await api.fetchSubscribedChannels()
                    : await localSubscriptions.allChannelsSortedBySubscriptionDate().map { $0.toChannel() }
                return .json(channels.map { LibraryItem.channel($0.id, $0.title) })
            case "playlist":
                guard auth.isSignedIn else { return .json([LibraryItem]()) }
                return .json(try await api.fetchUserPlaylists().map { LibraryItem.playlist($0.id, $0.title) })
            default: return .badRequest
            }
        } catch {
            return .youTubeFailed
        }
    }
}

// MARK: - Comments and live chat as JSON

struct PhoneComments: Encodable {
    struct Item: Encodable {
        let id: String
        let author: String
        let avatar: URL?
        let text: String
        let time: String
        let counts: String?
        let replies: String?
    }

    let items: [Item]
    let more: String?

    init(_ page: CommentsPage) {
        items = page.comments.map {
            Item(
                id: $0.id, author: $0.author, avatar: $0.authorAvatarURL, text: $0.text, time: $0.publishedTime,
                counts: $0.countsLine, replies: $0.repliesContinuation)
        }
        more = page.continuation
    }
}

struct PhoneChat: Encodable {
    struct Part: Encodable {
        let text: String
        let image: URL?
    }
    struct Item: Encodable {
        let id: String
        let author: String
        let authorId: String?
        let avatar: URL?
        let role: String?
        let amount: String?
        let parts: [Part]
    }

    let items: [Item]
    let removed: [String]
    let removedAuthors: [String]
    let more: String?
    let delaySeconds: Double

    init(_ page: LiveChatPage?) {
        items = (page?.messages ?? []).map { message in
            Item(
                id: message.id, author: message.author, authorId: message.authorChannelId,
                avatar: message.authorAvatarURL, role: message.role?.rawValue, amount: message.amount,
                parts: message.parts.map {
                    switch $0 {
                    case .text(let text): Part(text: text, image: nil)
                    case .emoji(let name, let imageURL): Part(text: name, image: imageURL)
                    }
                })
        }
        removed = page?.removedMessageIds ?? []
        removedAuthors = page?.removedAuthorChannelIds ?? []
        more = page?.continuation
        delaySeconds = (page?.delay ?? .zero) / .seconds(1)
    }
}
