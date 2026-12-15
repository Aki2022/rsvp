import AppKit
import SwiftUI

/// Captures key presses for the window it lives in and reports the physical
/// `keyCode`, so the Reader keys work the same on every keyboard layout and
/// input source (including while a Japanese IME is active).
///
/// A local event monitor is used instead of `keyDown` on a first responder so
/// the keys keep working whichever SwiftUI view currently has focus. The monitor
/// only sees events for its own window and is removed when the view goes away.
struct KeyEventCaptureView: NSViewRepresentable {
    /// Returns whether the key was handled (handled keys are not passed on).
    let handler: @MainActor (_ keyCode: UInt16, _ isARepeat: Bool) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(handler: handler)
    }

    func makeNSView(context: Context) -> CaptureView {
        let view = CaptureView()
        view.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: CaptureView, context: Context) {
        context.coordinator.handler = handler
    }

    static func dismantleNSView(_ nsView: CaptureView, coordinator: Coordinator) {
        nsView.onWindowChange = nil
        coordinator.detach()
    }

    final class CaptureView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }

    @MainActor
    final class Coordinator {
        var handler: @MainActor (UInt16, Bool) -> Bool
        private var monitor: Any?
        private weak var window: NSWindow?

        init(handler: @escaping @MainActor (UInt16, Bool) -> Bool) {
            self.handler = handler
        }

        func attach(to newWindow: NSWindow?) {
            guard newWindow !== window || monitor == nil else { return }
            detach()
            guard let newWindow else { return }
            window = newWindow
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak newWindow] event in
                // Local monitors run on the main thread.
                let keyCode = event.keyCode
                let isARepeat = event.isARepeat
                let isForThisWindow = event.window === newWindow
                let handled = MainActor.assumeIsolated {
                    guard let self, isForThisWindow else { return false }
                    return self.handler(keyCode, isARepeat)
                }
                return handled ? nil : event
            }
        }

        func detach() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
            window = nil
        }

        isolated deinit {
            detach()
        }
    }
}
