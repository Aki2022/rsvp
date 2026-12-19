import Foundation

/// Commands other apps (Raycast Quicklinks, scripts) can send through the `rsvp-clipboard://` scheme.
/// Only reading is exposed: a link must never be able to send the clipboard to an AI service.
enum AppURLCommand: Equatable {
    static let scheme = "rsvp-clipboard"

    /// `rsvp-clipboard://read` — the same as the shortcut and the menu's Read Clipboard.
    case readClipboard

    init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme else { return nil }
        switch url.host()?.lowercased() {
        case "read": self = .readClipboard
        default: return nil
        }
    }
}
