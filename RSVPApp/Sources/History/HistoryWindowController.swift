import AppKit
import RSVPCore
import SwiftUI

/// Owns the one History window. Opening it again brings the same window forward
/// and reloads the stored sessions.
@MainActor
final class HistoryWindowController {
    static let defaultContentSize = NSSize(width: 760, height: 540)

    private let coordinator: HistoryCoordinator
    private let settings: SettingsStore?
    /// The single window, created on first `show()` and reused afterwards.
    private(set) var window: NSWindow?

    init(coordinator: HistoryCoordinator, settings: SettingsStore? = nil) {
        self.coordinator = coordinator
        self.settings = settings
    }

    /// Shows the window, creating it on first use, and reloads the sessions.
    func show() {
        coordinator.refresh()
        let window = window ?? makeWindow()
        self.window = window
        let language = settings?.resolvedLanguage() ?? AppLanguage.system.resolvedLanguage()
        window.title = String(
            localized: "history.window.title",
            bundle: SettingsPresentation.bundle(for: language)
        )
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Closes the window if it is open. The window object stays for the next `show()`.
    func close() {
        window?.close()
    }

    private func makeWindow() -> NSWindow {
        let rootView = LocalizedHistoryRoot(coordinator: coordinator, settings: settings)
        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = []

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultContentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hosting
        window.setContentSize(Self.defaultContentSize)
        window.minSize = NSSize(width: 560, height: 400)
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}

private struct LocalizedHistoryRoot: View {
    let coordinator: HistoryCoordinator
    let settings: SettingsStore?

    var body: some View {
        HistoryView(coordinator: coordinator)
            .environment(\.locale, settings?.locale ?? .current)
    }
}
