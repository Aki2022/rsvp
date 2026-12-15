import AppKit
import SwiftUI

/// Owns the one History window. Opening it again brings the same window forward
/// and reloads the stored sessions.
@MainActor
final class HistoryWindowController {
    static let defaultContentSize = NSSize(width: 760, height: 540)

    private let coordinator: HistoryCoordinator
    /// The single window, created on first `show()` and reused afterwards.
    private(set) var window: NSWindow?

    init(coordinator: HistoryCoordinator) {
        self.coordinator = coordinator
    }

    /// Shows the window, creating it on first use, and reloads the sessions.
    func show() {
        coordinator.refresh()
        let window = window ?? makeWindow()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Closes the window if it is open. The window object stays for the next `show()`.
    func close() {
        window?.close()
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: HistoryView(coordinator: coordinator))
        hosting.sizingOptions = []

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultContentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hosting
        window.setContentSize(Self.defaultContentSize)
        window.title = String(localized: "history.window.title", defaultValue: "読書履歴")
        window.minSize = NSSize(width: 560, height: 400)
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}
