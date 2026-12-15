import AppKit
import SwiftUI

/// Records a global shortcut: click the field, then press the keys. A bare Escape cancels.
/// The physical key code is recorded, so the shortcut means the same key on any layout.
struct HotkeyRecorderView: View {
    let keyCode: UInt32
    let carbonModifiers: UInt32
    let registrationStatus: HotkeyRegistrationStatus?
    let onChange: (UInt32, UInt32) -> Void
    var onRecordingChanged: ((Bool) -> Void)? = nil

    @State private var isRecording = false
    @State private var showsModifierHint = false

    private var shortcutText: String {
        HotkeyFormatter.text(keyCode: keyCode, carbonModifiers: carbonModifiers)
    }

    private var defaultShortcutText: String {
        HotkeyFormatter.text(
            keyCode: GlobalHotkeyManager.defaultKeyCode,
            carbonModifiers: GlobalHotkeyManager.defaultCarbonModifiers
        )
    }

    private var isDefault: Bool {
        keyCode == GlobalHotkeyManager.defaultKeyCode
            && carbonModifiers == GlobalHotkeyManager.defaultCarbonModifiers
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    showsModifierHint = false
                    isRecording = true
                    onRecordingChanged?(true)
                } label: {
                    Group {
                        if isRecording {
                            Text("settings.hotkey.recording")
                        } else {
                            Text(verbatim: shortcutText)
                        }
                    }
                    .frame(minWidth: 180)
                }
                .background(
                    KeyCaptureRepresentable(
                        isCapturing: isRecording,
                        onKeyDown: handleKeyDown,
                        onFocusLost: { stopRecording() }
                    )
                )

                Button {
                    onChange(GlobalHotkeyManager.defaultKeyCode, GlobalHotkeyManager.defaultCarbonModifiers)
                } label: {
                    HStack(spacing: 4) {
                        Text("settings.hotkey.reset")
                        Text(verbatim: "(\(defaultShortcutText))")
                            .monospaced()
                    }
                }
                .disabled(isDefault)
            }

            if showsModifierHint {
                Text("settings.hotkey.needsModifier")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if case let .failed(status)? = registrationStatus {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("settings.hotkey.failed")
                        Text("settings.hotkey.failed.hint")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            Text("settings.hotkey.errorCode")
                            Text(verbatim: "\(Int(status))")
                                .monospacedDigit()
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func handleKeyDown(_ keyCode: UInt32, _ flags: NSEvent.ModifierFlags) {
        let modifiers = HotkeyFormatter.carbonModifiers(from: flags)
        switch HotkeyFormatter.evaluate(keyCode: keyCode, carbonModifiers: modifiers) {
        case let .record(newKeyCode, newModifiers):
            stopRecording()
            onChange(newKeyCode, newModifiers)
        case .cancel:
            stopRecording()
        case .needsModifier:
            showsModifierHint = true
        }
    }

    private func stopRecording() {
        let wasRecording = isRecording
        isRecording = false
        showsModifierHint = false
        if wasRecording {
            onRecordingChanged?(false)
        }
    }
}

/// Bridges AppKit key events into SwiftUI. Only the recording state takes key focus.
private struct KeyCaptureRepresentable: NSViewRepresentable {
    let isCapturing: Bool
    let onKeyDown: (UInt32, NSEvent.ModifierFlags) -> Void
    let onFocusLost: () -> Void

    func makeNSView(context: Context) -> KeyCaptureNSView {
        KeyCaptureNSView()
    }

    func updateNSView(_ view: KeyCaptureNSView, context: Context) {
        view.onKeyDown = onKeyDown
        view.onFocusLost = onFocusLost
        view.isCapturing = isCapturing
        if isCapturing, let window = view.window, window.firstResponder !== view {
            window.makeFirstResponder(view)
        }
    }
}

final class KeyCaptureNSView: NSView {
    var isCapturing = false {
        didSet {
            guard !isCapturing, window?.firstResponder === self else { return }
            window?.makeFirstResponder(nil)
        }
    }

    var onKeyDown: ((UInt32, NSEvent.ModifierFlags) -> Void)?
    var onFocusLost: (() -> Void)?

    override var acceptsFirstResponder: Bool { isCapturing }

    override func keyDown(with event: NSEvent) {
        guard isCapturing else {
            super.keyDown(with: event)
            return
        }
        onKeyDown?(UInt32(event.keyCode), event.modifierFlags)
    }

    /// Command-key combinations reach the window through key equivalents first, so take them here too.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isCapturing else { return super.performKeyEquivalent(with: event) }
        onKeyDown?(UInt32(event.keyCode), event.modifierFlags)
        return true
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned, isCapturing {
            onFocusLost?()
        }
        return resigned
    }
}
