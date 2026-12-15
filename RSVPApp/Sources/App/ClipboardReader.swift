import AppKit
import Foundation
import RSVPCore

/// The slice of `NSPasteboard` the reader needs, so tests can substitute it.
protocol PasteboardProviding {
    var accessBehavior: NSPasteboard.AccessBehavior { get }
    var types: [NSPasteboard.PasteboardType]? { get }
    func string(forType dataType: NSPasteboard.PasteboardType) -> String?
}

extension NSPasteboard: PasteboardProviding {}

/// Why the clipboard did or did not yield readable text. Each failure has its own
/// cause so the user is told what to do about it.
enum ClipboardReadResult: Equatable {
    /// Text that still has readable content after URL removal (the original text, unmodified).
    case text(String)
    /// The user chose "Always Deny" for this app in System Settings.
    case alwaysDenied
    /// The pasteboard advertises text but it could not be read (the user declined the prompt).
    case denied
    /// No text on the pasteboard (empty, or only non-text data such as an image).
    case emptyText
    /// Text exists but nothing is left after removing URLs.
    case urlsOnly
}

struct ClipboardReader {
    private let pasteboard: any PasteboardProviding

    init(pasteboard: any PasteboardProviding = NSPasteboard.general) {
        self.pasteboard = pasteboard
    }

    /// Reads the pasteboard. Reading text is what triggers the macOS clipboard
    /// access prompt, so call this only when a new session is about to start.
    func read() -> ClipboardReadResult {
        if pasteboard.accessBehavior == .alwaysDeny {
            return .alwaysDenied
        }

        let advertisesString = pasteboard.types?.contains(.string) ?? false
        guard let text = pasteboard.string(forType: .string) else {
            // Text was announced but could not be read: access was refused.
            // Without a .string type there is simply no text to read.
            return advertisesString ? .denied : .emptyText
        }

        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .emptyText
        }
        guard !TextCleaner.removingURLs(from: text).isEmpty else {
            return .urlsOnly
        }
        return .text(text)
    }
}

enum ClipboardPrivacySettings {
    static let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!

    /// Opens System Settings at Privacy & Security, where Pasteboard access is managed.
    @discardableResult
    static func open(using opener: (URL) -> Bool = { NSWorkspace.shared.open($0) }) -> Bool {
        opener(url)
    }
}

func openClipboardPrivacySettings() {
    ClipboardPrivacySettings.open()
}
