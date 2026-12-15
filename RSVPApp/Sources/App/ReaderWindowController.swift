import AppKit
import SwiftUI

/// Something that shows a Reader and can be brought forward or closed.
/// `AppState` talks to this so tests can replace the real window.
@MainActor
protocol ReaderPresenting: AnyObject {
    /// Shows the window for the first time.
    func show()
    /// Brings the already open window to the front without touching the session.
    func bringToFront()
    func close()
}

enum AppActivation {
    /// Brings the (menu bar only) app and its key window to the front.
    @MainActor
    static func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// The Reader window: titled, resizable, up to 960 × 460, centered on the screen
/// that holds the mouse pointer.
@MainActor
final class ReaderWindowController: NSObject, NSWindowDelegate, ReaderPresenting {
    let window: NSWindow
    private let viewModel: ReaderViewModel
    private var onClosed: (() -> Void)?

    init(viewModel: ReaderViewModel, screen: NSScreen? = nil, onClosed: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onClosed = onClosed

        let visibleFrame = (screen ?? Self.screenContainingMouse()).visibleFrame
        let size = ReaderLayout.windowSize(in: visibleFrame)
        let contentRect = NSRect(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()

        let hosting = NSHostingController(rootView: ReaderView(viewModel: viewModel))
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(size)
        window.setFrameOrigin(NSPoint(
            x: visibleFrame.midX - window.frame.width / 2,
            y: visibleFrame.midY - window.frame.height / 2
        ))
        window.title = "RSVP Clipboard"
        window.level = .normal
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 320, height: 200)
        window.delegate = self

        viewModel.onCloseRequested = { [weak self] in self?.close() }
    }

    static func screenContainingMouse() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }

    func show() {
        AppActivation.bringToFront()
        window.makeKeyAndOrderFront(nil)
        viewModel.start()
    }

    func bringToFront() {
        window.makeKeyAndOrderFront(nil)
        AppActivation.bringToFront()
    }

    func close() {
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        // Stops timers and AI work, removes the temporary diagram directory.
        // The app itself keeps running in the menu bar.
        viewModel.close()
        viewModel.onCloseRequested = nil
        let callback = onClosed
        onClosed = nil
        callback?()
    }
}
