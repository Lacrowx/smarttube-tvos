import Foundation
import SmartTubeCore

// MARK: - PhoneSettings

/// The app's settings as the phone page shows them. The page knows none of them: it draws what is
/// here and sends back a `PhoneSettingsChange`.
struct PhoneSettings: Encodable {
    struct Row: Encodable, Equatable {
        let id: String
        let title: String
        /// Of a choice, the index in `options`; of a switch 0 or 1.
        let value: Int
        let options: [String]?
    }

    struct Section: Encodable {
        let title: String
        let rows: [Row]
    }

    /// A row of Home or an entry of the sidebar.
    struct LayoutRow: Encodable, Equatable {
        let id: String
        let title: String
        let isOn: Bool
        /// One the viewer added, which can be removed.
        let isOwn: Bool
    }

    struct ChannelList: Encodable {
        struct Channel: Encodable, Equatable {
            let id: String
            let title: String
        }
        let list: PhoneSettingsChange.ChannelList
        let title: String
        let channels: [Channel]
    }

    let sections: [Section]
    let interface: Section
    let homeLook: Section
    let sidebarLook: Section
    let homeRows: [LayoutRow]
    let sidebarEntries: [LayoutRow]
    /// Below the other entries under a heading of their own, or empty while they are mixed in.
    let pinnedEntries: [LayoutRow]
    let channelLists: [ChannelList]

    @MainActor init(_ settings: AppSettings) {
        sections = PhoneSetting.sections(for: settings).map { Section($0, of: settings) }
        interface = Section(PhoneSetting.interface, of: settings)
        sidebarLook = Section(PhoneSetting.sidebarLook, of: settings)
        homeLook = Section(PhoneSetting.homeLook(for: settings), of: settings)
        homeRows = settings.tvHomeLayout.rows
            .filter { $0.source.isListed(in: settings) }
            .map {
                LayoutRow(id: $0.id, title: $0.name ?? $0.source.plainTitle, isOn: $0.isOn, isOwn: !$0.source.isBuiltIn)
            }
        let entries = settings.tvSidebarLayout.rows.map {
            LayoutRow(id: $0.id, title: AppSection($0.source).title, isOn: $0.isOn, isOwn: !$0.source.isBuiltIn)
        }
        sidebarEntries = settings.tvSidebarGroupsPinned ? entries.filter { !$0.isOwn } : entries
        pinnedEntries = settings.tvSidebarGroupsPinned ? entries.filter(\.isOwn) : []
        channelLists = PhoneSettingsChange.ChannelList.allCases.map { list in
            ChannelList(
                list: list, title: list.title,
                channels: list.channels(in: settings)
                    .sorted { $0.value.localizedCompare($1.value) == .orderedAscending }
                    .map {
                        let title = $0.value.isEmpty ? $0.key : $0.value
                        let speed = list == .speeds ? settings.channelPlaybackSpeeds[$0.key] : nil
                        return .init(id: $0.key, title: speed.map { "\(title) · \(playbackSpeedLabel($0))" } ?? title)
                    })
        }
    }
}

private extension PhoneSettings.Section {
    @MainActor init(_ section: PhoneSetting.Section, of settings: AppSettings) {
        title = section.title
        rows = section.settings.map {
            PhoneSettings.Row(id: $0.id, title: $0.title, value: $0.value(settings), options: $0.options)
        }
    }
}

private extension HomeRowSource {
    var plainTitle: String {
        switch self {
        case .builtIn(let kind): String(localized: String.LocalizationValue(kind.title))
        case .channel(_, let title), .playlist(_, let title): title
        case .topic(let query, _, _): query
        }
    }
}

// MARK: - PhoneSettingsChange

/// What the phone page asks to change.
enum PhoneSettingsChange: Decodable {
    enum ChannelList: String, Codable, CaseIterable {
        case speeds, blocked, excluded

        var title: String {
            switch self {
            case .speeds: String(localized: "Remembered Speeds")
            case .blocked: String(localized: "Blocked Channels")
            case .excluded: String(localized: "Excluded from SponsorBlock")
            }
        }

        func channels(in settings: AppSettings) -> [String: String] {
            switch self {
            case .speeds: settings.channelsWithSpeed
            case .blocked: settings.blockedChannels
            case .excluded: settings.sponsorBlockExcludedChannels
            }
        }

        func remove(_ channelId: String, from settings: inout AppSettings) {
            switch self {
            case .speeds: settings.forgetPlaybackSpeed(ofChannel: channelId)
            case .blocked: settings.blockedChannels.removeValue(forKey: channelId)
            case .excluded: settings.sponsorBlockExcludedChannels.removeValue(forKey: channelId)
            }
        }
    }

    case set(id: String, value: Int)
    case moveRow(id: String, toPlaceOf: String)
    case switchRow(id: String, isOn: Bool)
    case removeRow(id: String)
    /// A blank name is the row's own title again.
    case renameRow(id: String, name: String)
    case moveSidebarEntry(id: String, toPlaceOf: String)
    case switchSidebarEntry(id: String, isOn: Bool)
    case removeSidebarEntry(id: String)
    case addSidebarChannel(id: String, title: String)
    case addSidebarPlaylist(id: String, title: String)
    case addChannel(id: String, title: String)
    case addPlaylist(id: String, title: String)
    case addTopic(query: String, order: HomeTopicOrder, period: HomeTopicPeriod)
    case removeChannel(list: ChannelList, id: String)
    case reset

    /// As the TV's Settings change them, so a reset is the store's own, but the phone page stays on:
    /// it would close under whoever pressed the button.
    @MainActor func apply(to store: SettingsStore) {
        guard case .reset = self else { return apply(to: &store.settings) }
        let phonePageEnabled = store.settings.phonePageEnabled
        store.reset()
        store.settings.phonePageEnabled = phonePageEnabled
    }

    @MainActor private func apply(to settings: inout AppSettings) {
        func row(_ id: String) -> HomeRowSource? {
            settings.tvHomeLayout.rows.first { $0.id == id }?.source
        }
        func sidebarEntry(_ id: String) -> SidebarEntry? {
            settings.tvSidebarLayout.rows.first { $0.id == id }?.source
        }
        switch self {
        case .set(let id, let value):
            guard let setting = PhoneSetting.all(for: settings).flatMap(\.settings).first(where: { $0.id == id }),
                (0..<(setting.options?.count ?? 2)).contains(value)
            else { return }
            setting.set(&settings, value)
        case .moveRow(let id, let other):
            guard let source = row(id), let other = row(other) else { return }
            settings.tvHomeLayout.move(source, toPlaceOf: other)
        case .switchRow(let id, let isOn):
            guard let source = row(id) else { return }
            settings.tvHomeLayout.setOn(isOn, for: source)
        case .removeRow(let id):
            guard let source = row(id) else { return }
            settings.setOnHome(false, source)
        case .renameRow(let id, let name):
            guard let source = row(id) else { return }
            settings.tvHomeLayout.edit(source, to: source, name: name)
        case .moveSidebarEntry(let id, let other):
            guard let entry = sidebarEntry(id), let other = sidebarEntry(other) else { return }
            settings.moveInSidebar(entry, toPlaceOf: other)
        case .switchSidebarEntry(let id, let isOn):
            guard let entry = sidebarEntry(id) else { return }
            settings.tvSidebarLayout.setOn(isOn, for: entry)
        case .removeSidebarEntry(let id):
            guard let entry = sidebarEntry(id) else { return }
            settings.setInSidebar(false, entry)
        case .addSidebarChannel(let id, let title): settings.setInSidebar(true, .channel(id: id, title: title))
        case .addSidebarPlaylist(let id, let title): settings.setInSidebar(true, .playlist(id: id, title: title))
        case .addChannel(let id, let title): settings.setOnHome(true, .channel(id: id, title: title))
        case .addPlaylist(let id, let title): settings.setOnHome(true, .playlist(id: id, title: title))
        case .addTopic(let query, let order, let period):
            let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return }
            settings.setOnHome(true, .topic(query, order: order, period: period))
        case .removeChannel(let list, let id): list.remove(id, from: &settings)
        case .reset: return
        }
    }
}
