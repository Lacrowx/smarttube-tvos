import SmartTubeCore
import SwiftUI

// MARK: - EditableRowSource
//
// What Settings needs to show and change a `RowLayout`: Home's rows (Home Layout) or the sidebar's
// entries (Sidebar). Both share the editor, the pages that add the viewer's own rows, and the button
// that adds a channel or playlist from its page.

protocol EditableRowSource: RowLayoutSource {
    var title: Text { get }
    var symbol: String { get }
    /// What kind of the viewer's own rows this is; nil for the app's.
    var ownKind: OwnRowKind? { get }
    /// Whether Settings lists the row at all.
    func isListed(in settings: AppSettings) -> Bool
    /// The heading of the viewer's own rows while they are a group of their own, below the app's.
    static func ownRowsHeading(in settings: AppSettings) -> LocalizedStringKey?

    static func channel(id: String, title: String) -> Self
    static func playlist(id: String, title: String) -> Self
    /// Where the settings keep the layout.
    static var layout: WritableKeyPath<AppSettings, RowLayout<Self>> { get }
    static var texts: RowLayoutTexts { get }
    static func editorRowID(_ rowID: String) -> String
}

extension EditableRowSource {
    func isListed(in settings: AppSettings) -> Bool { true }
    static func ownRowsHeading(in settings: AppSettings) -> LocalizedStringKey? { nil }
}

extension RowLayout.Row where Source: EditableRowSource {
    var title: Text {
        name.map { Text(verbatim: $0) } ?? source.title  // verbatim: what the viewer typed
    }
}

/// The kinds of rows a viewer adds: each has a page under Add or Remove.
enum OwnRowKind: Hashable {
    case channel, playlist, topic, video
}

struct RowLayoutTexts {
    /// The editor's heading, and what it says while no row and while a row is picked up.
    let rows: LocalizedStringKey
    let restingHint: LocalizedStringKey
    let movingHint: LocalizedStringKey
    /// On a channel's or a playlist's page, and the title of the sheet that places it.
    let add: LocalizedStringKey
    let added: LocalizedStringKey
    let addSymbol: String
    let addedSymbol: String
    let addHint: LocalizedStringKey
    let removeHint: LocalizedStringKey
    let addButtonID: String
    /// Below the followed channels and the playlists under Add or Remove.
    let otherChannelHint: LocalizedStringKey
    let otherPlaylistHint: LocalizedStringKey
}

extension AppSettings {
    /// Whether the layout of `source`'s kind shows it.
    func isShown<Source: EditableRowSource>(_ source: Source) -> Bool {
        self[keyPath: Source.layout].isOn(source)
    }

    /// Adds one of the viewer's own rows to its layout (turning it on when it is there already) or
    /// removes it.
    mutating func setShown<Source: EditableRowSource>(_ isShown: Bool, _ source: Source) {
        if isShown { self[keyPath: Source.layout].show(source) } else { self[keyPath: Source.layout].remove(source) }
    }
}

// MARK: - Home's rows

extension HomeRowSource: EditableRowSource {
    var ownKind: OwnRowKind? {
        switch self {
        case .builtIn: nil
        case .channel: .channel
        case .playlist: .playlist
        case .topic: .topic
        }
    }

    /// Hide Shorts takes the Shorts row off Home, so it isn't in Settings either.
    func isListed(in settings: AppSettings) -> Bool {
        !(settings.hideShorts && self == .builtIn(.shorts))
    }

    static var layout: WritableKeyPath<AppSettings, HomeLayout> { \.tvHomeLayout }

    static var texts: RowLayoutTexts {
        RowLayoutTexts(
            rows: "Rows",
            restingHint: "Select a row to move it. Press and hold to turn it off.",
            movingHint: "Press up or down to move the row, then select to put it down.",
            add: "Add to Home", added: "On Home", addSymbol: AppSymbol.addToHome, addedSymbol: AppSymbol.isOnHome,
            addHint: "Add to Home", removeHint: "Remove from Home", addButtonID: AccessibilityID.addToHomeButton,
            otherChannelHint: "To add another channel, open it and select “Add to Home”.",
            otherPlaylistHint: "To add another playlist, open it and select “Add to Home”.")
    }

    static func editorRowID(_ rowID: String) -> String { AccessibilityID.settingsHomeRow(rowID) }
}
