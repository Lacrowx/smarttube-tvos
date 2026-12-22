import Foundation
import SmartTubeCore

/// The page itself (`Resources/phone-page.html`), in the app's language.
@MainActor
enum PhonePageDocument {
    static func response() -> PhoneHTTPResponse {
        guard let url = Bundle.module.url(forResource: "phone-page", withExtension: "html"),
            let page = try? String(contentsOf: url, encoding: .utf8),
            // Escapes the slashes, so no text can close the script it is in.
            let texts = try? JSONSerialization.data(withJSONObject: texts)
        else { return .notFound }
        let nonce = UUID().uuidString
        let language = Locale.appLanguage.language
        let html = page.replacing("{{nonce}}", with: nonce)
            .replacing("{{language}}", with: language.minimalIdentifier)
            .replacing("{{direction}}", with: language.characterDirection == .rightToLeft ? "rtl" : "ltr")
            .replacing("{{texts}}", with: String(bytes: texts, encoding: .utf8) ?? "{}")
        return PhoneHTTPResponse(
            contentType: "text/html; charset=utf-8",
            headers: [
                "Content-Security-Policy":
                    "default-src 'none'; script-src 'nonce-\(nonce)'; style-src 'nonce-\(nonce)'; img-src https:; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
                "Referrer-Policy": "no-referrer",
            ],
            body: Data(html.utf8))
    }

    private static var texts: [String: String] {
        [
            "done": String(localized: "Done"),
            "openInBrave": String(localized: "Open in Brave"),
            "comments": String(localized: "Comments"),
            "chat": String(localized: "Live Chat"),
            "interface": String(localized: "Interface"),
            "settings": String(localized: "Settings"),
            "nothingPlaying": String(localized: "Play a video on your Apple TV to see its comments here."),
            "noComments": String(localized: "No comments"),
            "commentsFailed": String(localized: "Couldn't load comments."),
            "noChat": String(localized: "This live stream has no chat."),
            "chatFailed": String(localized: "Couldn't load the live chat."),
            "chatEnded": String(localized: "The live chat has ended."),
            "replies": String(localized: "Show Replies"),
            "more": String(localized: "Load More"),
            "retry": String(localized: "Try Again"),
            "noAnswer": String(localized: "Your Apple TV isn't answering. Open SmartTube on it."),
            "scanAgain": String(localized: "Scan the QR code on your Apple TV again."),
            "enterPIN": String(localized: "Enter PIN to continue"),
            "unlock": String(localized: "Unlock"),
            "rows": String(localized: "Rows"),
            "move": String(localized: "Move"),
            "remove": String(localized: "Remove from Home"),
            "entries": String(localized: "Entries"),
            "pinned": String(localized: "Pinned"),
            "removeFromSidebar": String(localized: "Remove from Sidebar"),
            "removeChannel": String(localized: "Remove"),
            "addEntries": String(localized: "Add or Remove Entries"),
            "addToSidebar": String(localized: "Add to Sidebar"),
            "addRows": String(localized: "Add or Remove Rows"),
            "channel": String(localized: "Channel"),
            "playlist": String(localized: "Playlist"),
            "topic": String(localized: "Topic"),
            "topicExample": String(localized: "For example Cooking"),
            "newest": String(localized: "Newest"),
            "mostViewed": String(localized: "Most Viewed"),
            "liveNow": String(localized: "Live Now"),
            "thisWeek": String(localized: "This week"),
            "thisMonth": String(localized: "This month"),
            "thisYear": String(localized: "This year"),
            "uploadDate": String(localized: "Upload date"),
            "rename": String(localized: "Rename"),
            "addToHome": String(localized: "Add to Home"),
            "empty": String(localized: "Nothing here yet"),
            "backup": String(localized: "Backup"),
            "saveBackup": String(localized: "Save Settings to a File"),
            "restoreBackup": String(localized: "Restore Settings from a File"),
            "restoreQuestion": String(localized: "Restore these settings?"),
            "restoreExplanation": String(
                localized:
                    "This replaces all settings, your lists of channels, your Home layout and your sidebar, and adds the channels you followed without an account. The Settings PIN stays as it is."
            ),
            "noBackup": String(localized: "This file has no SmartTube settings."),
            "reset": String(localized: "Reset All Settings"),
            "resetQuestion": String(localized: "Reset all settings?"),
            "resetExplanation": String(
                localized:
                    "This also removes the Settings PIN, your lists of excluded and blocked channels, your Home layout and your sidebar with its pinned entries."
            ),
        ]
    }
}
