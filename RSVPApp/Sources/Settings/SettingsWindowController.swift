import AppKit
import SwiftUI

/// Owns the single Settings window. The window is created once and reused, so closing it keeps
/// the state and the next `show()` brings it back to the front.
@MainActor
final class SettingsWindowController {
    private let settings: SettingsStore
    private let hostingController: NSHostingController<SettingsView>
    private lazy var window: NSWindow = {
        let window = NSWindow(contentViewController: hostingController)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 680, height: 560))
        window.center()
        return window
    }()

    init(settings: SettingsStore, rootView: SettingsView) {
        self.settings = settings
        hostingController = NSHostingController(rootView: rootView)
    }

    var isVisible: Bool {
        window.isVisible
    }

    /// Shows the window, or brings the existing one to the front. The title follows the in-app language.
    func show() {
        window.title = String(
            localized: "settings.window.title",
            bundle: SettingsPresentation.bundle(for: settings.resolvedLanguage())
        )
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window.close()
    }
}
