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

    struct HomeRow: Encodable, Equatable {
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
    let homeLook: Section
    let homeRows: [HomeRow]
    let channelLists: [ChannelList]

    @MainActor init(_ settings: AppSettings) {
        sections = PhoneSetting.sections(for: settings).map { Section($0, of: settings) }
        homeLook = Section(PhoneSetting.homeLook(for: settings), of: settings)
        // Hide Shorts takes the Shorts row off Home, so it isn't here either.
        homeRows = settings.tvHomeLayout.rows
            .filter { !(settings.hideShorts && $0.source == .builtIn(.shorts)) }
            .map {
                HomeRow(id: $0.id, title: $0.source.plainTitle, isOn: $0.isOn, isOwn: $0.source.kind == nil)
            }
        channelLists = PhoneSettingsChange.ChannelList.allCases.map { list in
            ChannelList(
                list: list, title: list.title,
                channels: settings[keyPath: list.channels]
                    .sorted { $0.value.localizedCompare($1.value) == .orderedAscending }
                    .map { .init(id: $0.key, title: $0.value.isEmpty ? $0.key : $0.value) })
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
        case .topic(let query, _): query
        }
    }
}

// MARK: - PhoneSettingsChange

/// What the phone page asks to change.
enum PhoneSettingsChange: Decodable {
    enum ChannelList: String, Codable, CaseIterable {
        case blocked, excluded

        var title: String {
            switch self {
            case .blocked: String(localized: "Blocked Channels")
            case .excluded: String(localized: "Excluded Channels")
            }
        }

        var channels: WritableKeyPath<AppSettings, [String: String]> {
            switch self {
            case .blocked: \.blockedChannels
            case .excluded: \.sponsorBlockExcludedChannels
            }
        }
    }

    case set(id: String, value: Int)
    case moveRow(id: String, toPlaceOf: String)
    case switchRow(id: String, isOn: Bool)
    case removeRow(id: String)
    case addChannel(id: String, title: String)
    case addPlaylist(id: String, title: String)
    case addTopic(query: String, order: HomeTopicOrder)
    case removeChannel(list: ChannelList, id: String)
    case reset

    /// As the TV's Settings change them, so a reset is the store's own.
    @MainActor func apply(to store: SettingsStore) {
        guard case .reset = self else { return apply(to: &store.settings) }
        store.reset()
    }

    @MainActor private func apply(to settings: inout AppSettings) {
        func row(_ id: String) -> HomeRowSource? {
            settings.tvHomeLayout.rows.first { $0.id == id }?.source
        }
        switch self {
        case .set(let id, let value):
            let all = PhoneSetting.sections(for: settings) + [PhoneSetting.homeLook(for: settings)]
            guard let setting = all.flatMap(\.settings).first(where: { $0.id == id }),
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
        case .addChannel(let id, let title): settings.setOnHome(true, .channel(id: id, title: title))
        case .addPlaylist(let id, let title): settings.setOnHome(true, .playlist(id: id, title: title))
        case .addTopic(let query, let order):
            let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return }
            settings.setOnHome(true, .topic(query, order: order))
        case .removeChannel(let list, let id): settings[keyPath: list.channels].removeValue(forKey: id)
        case .reset: return
        }
    }
}
